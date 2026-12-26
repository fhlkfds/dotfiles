#!/usr/bin/env bash
# The security fixture intentionally isolates HOME/PATH; later checks use the original values.
# shellcheck disable=SC2030,SC2031
set -euo pipefail

repo_root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
parser="$repo_root/menu/.config/lmenu/lmenu-parse.py"
menu="$repo_root/menu/.config/lmenu/menu.jsonc"
cli="$repo_root/menu/.local/bin/lmenu"
test_root=$(mktemp -d -t lmenu-test.XXXXXX)
trap 'rm -rf -- "$test_root"' EXIT

fail() {
  printf 'FAIL: %s
' "$1" >&2
  exit 1
}

require_jq() {
  command -v jq >/dev/null 2>&1 || {
    printf 'skip: jq is not installed
'
    exit 0
  }
}

require_jq

# The shipped menu must parse and every id must resolve to a real branch.
LMENU_MENU="$menu" LMENU_EXTENSIONS=/nonexistent python3 "$parser" validate \
  >"$test_root/validate.out" 2>&1 ||
  fail 'the shipped menu does not parse'
grep -Fq 'ok:' "$test_root/validate.out" || fail 'validate did not report success'

# The dotted id is the tree: style.bar.position nests under style.bar.
LMENU_MENU="$menu" LMENU_EXTENSIONS=/nonexistent python3 "$parser" rows style.bar \
  >"$test_root/bar.out"
grep -Fq 'style.bar.position' "$test_root/bar.out" ||
  fail 'style.bar.position is not a child of style.bar'
grep -Fq 'style.bar.toggle' "$test_root/bar.out" ||
  fail 'style.bar.toggle is not a child of style.bar'
grep -Fq 'style.theme' "$test_root/bar.out" &&
  fail 'style.theme leaked into the style.bar view'

# Aliases route, case-insensitively and with underscores folded to dashes.
[[ $(LMENU_MENU="$menu" LMENU_EXTENSIONS=/nonexistent python3 "$parser" route Themes) == style.theme ]] ||
  fail 'the "Themes" alias does not route to style.theme'
[[ $(LMENU_MENU="$menu" LMENU_EXTENSIONS=/nonexistent python3 "$parser" route system_info) == about ]] ||
  fail 'underscores are not folded when routing aliases'
[[ $(LMENU_MENU="$menu" LMENU_EXTENSIONS=/nonexistent python3 "$parser" route '') == '' ]] ||
  fail 'an empty route does not resolve to the root'
[[ $(LMENU_MENU="$menu" LMENU_EXTENSIONS=/nonexistent python3 "$parser" route nope.nope) == nope.nope ]] ||
  fail 'an unknown route does not fall back to a literal id'

# Guard batching: when hides, checked ticks, disabled dims and stays visible.
cat >"$test_root/guards.jsonc" <<'JSON'
[
  { "id": "g", "label": "Guards" },
  { "id": "g.shown", "label": "Shown", "when": "true", "action": "true" },
  { "id": "g.hidden", "label": "Hidden", "when": "false", "action": "true" },
  { "id": "g.ticked", "label": "Ticked", "checked": "true", "action": "true" },
  { "id": "g.dim", "label": "Dim", "disabled": "true", "action": "true" },
  { "id": "g.broken", "label": "Broken", "when": "if then fi ((", "action": "true" },
  { "id": "g.exits", "label": "Exits", "when": "exit 3", "action": "true" }
]
JSON
LMENU_MENU="$test_root/guards.jsonc" LMENU_EXTENSIONS=/nonexistent \
  python3 "$parser" rows g >"$test_root/guards.out"
grep -Fq 'Shown' "$test_root/guards.out" || fail 'a true "when" guard hid its row'
grep -Fq 'Hidden' "$test_root/guards.out" && fail 'a false "when" guard did not hide its row'
grep -Pq 'Ticked\t✓' "$test_root/guards.out" || fail 'a true "checked" guard did not tick its row'
grep -Pq 'Dim\t✓' "$test_root/guards.out" || fail 'a true "disabled" guard did not tick its row'
grep -Fq '#urgent:' "$test_root/guards.out" || fail 'disabled rows are not reported as urgent'
grep -Fq 'Broken' "$test_root/guards.out" &&
  fail 'a guard with a bash syntax error was treated as true'
grep -Fq 'Exits' "$test_root/guards.out" &&
  fail 'a guard exiting nonzero was treated as true'
# A broken guard must not abort the render: its siblings still came through.
grep -Fq 'Shown' "$test_root/guards.out" ||
  fail 'a broken guard aborted the whole render'

# A disabled row is not selectable.
[[ $(LMENU_MENU="$test_root/guards.jsonc" LMENU_EXTENSIONS=/nonexistent \
  python3 "$parser" resolve g g.dim | cut -f1) == disabled ]] ||
  fail 'a disabled row resolved to a runnable action'

# The overlay merges per key: same id keeps its position and its undeclared
# fields, a new id appends, and its parent comes from the dotted id.
cat >"$test_root/overlay.jsonc" <<'JSON'
// retitle one shipped row and add one of our own
[
  { "id": "g.shown", "label": "Renamed" },
  { "id": "g.extra", "label": "Extra", "action": "true" }
]
JSON
LMENU_MENU="$test_root/guards.jsonc" LMENU_EXTENSIONS="$test_root/overlay.jsonc" \
  python3 "$parser" rows g >"$test_root/overlay.out"
grep -Fq 'Renamed' "$test_root/overlay.out" || fail 'the overlay did not retitle a shipped row'
grep -Fq 'Extra' "$test_root/overlay.out" || fail 'the overlay did not add a new row'
[[ $(grep -c . "$test_root/overlay.out") -gt 0 ]] || fail 'the overlay emptied the view'
[[ $(head -n 1 "$test_root/overlay.out" | cut -f2) == Renamed ]] ||
  fail 'the retitled row lost its original position'
[[ $(grep -Fc 'g.extra' "$test_root/overlay.out") == 1 ]] ||
  fail 'the appended row is not in its inferred parent'
LMENU_MENU="$test_root/guards.jsonc" LMENU_EXTENSIONS="$test_root/overlay.jsonc" \
  python3 "$parser" resolve g g.shown >"$test_root/kept.out"
grep -Fq 'true' "$test_root/kept.out" ||
  fail 'the retitled row lost the action it did not redeclare'

# A broken overlay warns and falls back to the shipped menu.
printf '%s\n' '[ { "id": "g.shown"' >"$test_root/broken.jsonc"
LMENU_MENU="$test_root/guards.jsonc" LMENU_EXTENSIONS="$test_root/broken.jsonc" \
  python3 "$parser" rows g >"$test_root/broken.out" 2>"$test_root/broken.err"
grep -Fq 'ignoring broken extension file' "$test_root/broken.err" ||
  fail 'a broken overlay did not warn'
grep -Fq 'Shown' "$test_root/broken.out" ||
  fail 'a broken overlay did not fall back to the shipped menu'

# iconFont is accepted and discarded so Omarchy-shaped files parse cleanly.
printf '%s\n' '[ { "id": "x", "label": "X", "iconFont": "nerd", "action": "true" } ]' \
  >"$test_root/iconfont.jsonc"
LMENU_MENU="$test_root/iconfont.jsonc" LMENU_EXTENSIONS=/nonexistent \
  python3 "$parser" rows '' >/dev/null || fail 'iconFont was not accepted and discarded'

# The dry run resolves guards and names the kind of each row.
LMENU_MENU="$menu" LMENU_EXTENSIONS=/nonexistent python3 "$parser" --dry-run system \
  >"$test_root/system.out"
grep -Fq 'systemctl poweroff' "$test_root/system.out" ||
  fail 'the System menu does not shut down through systemctl'
grep -Fq 'omarchy' "$test_root/system.out" &&
  fail 'the System menu still calls an omarchy script'

# Security settings are menus, not editors. Guards hide helpers that are not
# deployed, and YubiKey actions keep their terminal open.
(
export HOME="$test_root/security-home"
mkdir -p "$HOME/.config/hypr/scripts" "$HOME/.local/bin" "$test_root/security-bin"
# Use only explicitly supplied commands when evaluating the security guards.
for cmd in bash python3 grep jq; do
  ln -s "$(command -v "$cmd")" "$test_root/security-bin/$cmd"
done
export PATH="$test_root/security-bin"
LMENU_MENU="$menu" LMENU_EXTENSIONS=/nonexistent python3 "$parser" --dry-run setup.security \
  >"$test_root/security-missing.out"
if grep -Eq 'Lock screen|Idle settings' "$test_root/security-missing.out"; then
  fail 'undeployed security helpers were offered'
fi
for helper in "$HOME/.config/hypr/scripts/hypridle-profile" \
  "$HOME/.local/bin/screensaver-lock" "$test_root/security-bin/yubikey-auth" \
  "$test_root/security-bin/pacman" "$test_root/security-bin/sudo"; do
  printf '#!/bin/bash\nexit 0\n' >"$helper"
  /usr/bin/chmod +x "$helper"
done
LMENU_MENU="$menu" LMENU_EXTENSIONS=/nonexistent python3 "$parser" --dry-run setup.security \
  >"$test_root/security.out"
for section in YubiKey 'Lock screen' 'Idle settings'; do
  grep -Fq "$section" "$test_root/security.out" ||
    fail "the Security menu is missing $section"
done
grep -Fq "\${EDITOR:-nvim}" "$test_root/security.out" &&
  fail 'the Security menu still opens a config file in an editor'

LMENU_MENU="$menu" LMENU_EXTENSIONS=/nonexistent python3 "$parser" --dry-run setup.security.yubikey \
  >"$test_root/yubikey-menu.out"
grep -Fq 'yubikey-auth status' "$test_root/yubikey-menu.out" ||
  fail 'YubiKey status can still disappear when status is incomplete'
grep -Fq 'yubikey-auth setup --enroll-fingerprint;' "$test_root/yubikey-menu.out" ||
  fail 'the YubiKey menu cannot set up the first key'
grep -Fq 'yubikey-auth add --enroll-fingerprint;' "$test_root/yubikey-menu.out" ||
  fail 'the YubiKey menu cannot add another key'
for action in setup add; do
  grep -Fq "yubikey-auth $action --mode pin" "$test_root/yubikey-menu.out" ||
    fail "the YubiKey menu cannot $action a PIN key"
done
grep -Fq 'yubikey-auth remove;' "$test_root/yubikey-menu.out" ||
  fail 'the YubiKey menu cannot remove the last registered key'
# Every YubiKey entry must park on a prompt so a failure stays readable instead
# of the window vanishing or dropping the reader into a bare shell.
while read -r line; do
  grep -Fq 'Press Enter to close' <<<"$line" ||
    fail "a YubiKey menu action does not wait before closing: $line"
  grep -Fq 'kitty --hold' <<<"$line" &&
    fail "a YubiKey menu action still uses hold instead of a prompt: $line"
done < <(grep -F 'kitty ' "$test_root/yubikey-menu.out")
grep -Fq 'pam-u2f libfido2' "$test_root/yubikey-menu.out" ||
  fail 'the YubiKey menu does not offer the PAM-U2F prerequisites'

LMENU_MENU="$menu" LMENU_EXTENSIONS=/nonexistent python3 "$parser" --dry-run setup.security.lock \
  >"$test_root/lock-menu.out"
grep -Fq 'setup.security.lock.layout' "$test_root/lock-menu.out" ||
  fail 'the lock screen menu has no layout selector'
LMENU_MENU="$menu" LMENU_EXTENSIONS=/nonexistent python3 "$parser" --dry-run setup.security.lock.layout \
  >"$test_root/lock-layout-menu.out"
for unsupported_layout in 'Layout 1' 'Layout 10' 'Layout 11' 'Layout 18'; do
  ! grep -Pq "\t\Q$unsupported_layout\E\t" "$test_root/lock-layout-menu.out" ||
    fail "the lock menu exposes unsupported $unsupported_layout"
done
)

# The CLI resolves its own parser and dry-runs without launching rofi.
LMENU_MENU="$menu" LMENU_EXTENSIONS=/nonexistent LMENU_PARSER="$parser" \
  "$cli" --dry-run system >"$test_root/cli.out"
grep -Fq 'system.reboot' "$test_root/cli.out" ||
  fail 'the CLI dry run does not reach the System menu'

# The ratio toggle reads its ratio live rather than hard-coding one. Its on/off
# state lives under XDG_STATE_HOME, so both calls get a fresh directory;
# otherwise a ratio the user has toggled on makes this report "1".
XDG_STATE_HOME="$test_root/ratio-state" HYPRCTL="$test_root/fake-hyprctl" \
  "$repo_root/menu/.local/bin/lmenu-toggle-ratio" status >"$test_root/ratio.out"
grep -qx '0' "$test_root/ratio.out" || fail 'the ratio toggle does not report an off state'
cat >"$test_root/fake-hyprctl" <<'FAKE'
#!/usr/bin/env bash
printf '{"float": 0.55}\n'
FAKE
chmod +x "$test_root/fake-hyprctl"
XDG_STATE_HOME="$test_root/ratio-state" HYPRCTL="$test_root/fake-hyprctl" \
  "$repo_root/menu/.local/bin/lmenu-toggle-ratio" --dry-run toggle >"$test_root/ratio2.out"
grep -Fq 'save master:mfact=0.55' "$test_root/ratio2.out" ||
  fail 'the ratio toggle does not read the live ratio before overriding it'

# Providers generate their own rows. The themes provider must strip the
# asterisk `theme list` uses to mark the active theme, and must tick exactly
# the theme `theme current` reports.
if [[ -x $HOME/.local/bin/theme ]]; then
  LMENU_MENU="$menu" LMENU_EXTENSIONS=/nonexistent python3 "$parser" rows style.theme \
    >"$test_root/themes.out"
  grep -Pq '\tstyle\.theme#\*' "$test_root/themes.out" &&
    fail 'the themes provider kept the active-theme marker as a slug'
  current=$("$HOME/.local/bin/theme" current)
  grep -Pq "\t\Q$current\E\t✓" "$test_root/themes.out" ||
    fail 'the themes provider does not tick the active theme'
fi

# The fonts provider ticks whatever fc-match resolves to.
if command -v fc-match >/dev/null; then
  LMENU_MENU="$menu" LMENU_EXTENSIONS=/nonexistent python3 "$parser" rows style.font \
    >"$test_root/fonts.out"
  [[ $(grep -Fc '✓' "$test_root/fonts.out") == 1 ]] ||
    fail 'the fonts provider does not tick exactly one family'
fi

# Install rows dim when the package is present; Remove rows hide when it is not.
LMENU_MENU="$menu" LMENU_EXTENSIONS=/nonexistent python3 "$parser" --dry-run install.browser \
  >"$test_root/install.out"
grep -Pq 'Firefox\t' "$test_root/install.out" ||
  fail 'the Install menu dropped a row instead of dimming it'

# Rows must render as "icon  label" with no id leaking into the visible text.
# Tab is an IFS whitespace character, so a naive `IFS=$'\t' read` collapses the
# two tabs of an empty suffix and shifts the id into the suffix column - which
# both duplicated the label on screen and left the id empty, making unticked
# rows unselectable.
LMENU_MENU="$menu" LMENU_EXTENSIONS=/nonexistent LMENU_PARSER="$parser" \
  "$cli" --dry-run-display '' >"$test_root/display-all.out"
# The root's own rows come first; the nested search rows follow them.
root_direct=$(LMENU_MENU="$menu" LMENU_EXTENSIONS=/nonexistent python3 "$parser" rows '' |
  sed -n 's/^#direct://p')
((root_direct > 0)) || fail 'the parser reported no root sections'
head -n "$root_direct" "$test_root/display-all.out" >"$test_root/display.out"
grep -q '/' "$test_root/display.out" &&
  fail 'a nested search row was rendered among the root sections'
# A row may carry a suffix column, but only a chevron or a tick belongs there -
# never an id. Strip a trailing suffix, then require what is left to be a single
# "icon  label" pair.
while IFS= read -r rendered; do
  stripped=${rendered%%[[:space:]]*[›✓]}
  [[ $stripped == *"  "*"  "* ]] &&
    fail "row \"$rendered\" has an unexpected third column; an id leaked into the label"
done <"$test_root/display.out"
grep -Fq 'Apps  apps' "$test_root/display.out" &&
  fail 'the Apps row still repeats its id after its label'
grep -Fq 'Learn  learn' "$test_root/display.out" &&
  fail 'the Learn row still repeats its id after its label'

# A ticked row keeps its check mark, and an unticked row still yields its id
# (the same collapse previously left row_id empty on every unticked row).
LMENU_MENU="$menu" LMENU_EXTENSIONS=/nonexistent LMENU_PARSER="$parser" \
  "$cli" --dry-run-display trigger.toggle >"$test_root/toggle-display.out"
grep -Fq '✓' "$test_root/toggle-display.out" ||
  fail 'ticked toggle rows lost their check mark'
[[ $(LMENU_MENU="$menu" LMENU_EXTENSIONS=/nonexistent python3 "$parser" \
  resolve '' apps | cut -f1) == provider ]] ||
  fail 'the Apps row does not resolve to its provider'

# Learn rows: every reference opens in the default browser via xdg-open
# rather than a hard-coded browser binary, or reuses the Super+K palette.
LMENU_MENU="$menu" LMENU_EXTENSIONS=/nonexistent python3 "$parser" --dry-run learn \
  >"$test_root/learn.out"
grep -qv '^#' "$test_root/learn.out" || fail 'the Learn menu has no rows'
while IFS= read -r learn_row; do
  [[ $learn_row == \#* ]] && continue
  case $learn_row in
    *"xdg-open http"*|*"quickshell ipc call keybinds toggle") ;;
    *) fail "Learn row \"$learn_row\" neither uses xdg-open nor the keybinds palette" ;;
  esac
done <"$test_root/learn.out"

# Every entry needs an icon. Nerd Font glyphs in the U+E000 private-use range
# do not survive every editing path, so the menu uses the U+F0000 plane and this
# guards against a glyph being silently dropped to an empty string again.
LMENU_MENU="$menu" LMENU_EXTENSIONS=/nonexistent python3 - "$menu" <<'PYCHECK' ||
import json, pathlib, re, sys
src = pathlib.Path(sys.argv[1]).read_text()
stripped = "\n".join("" if l.lstrip().startswith("//") else l for l in src.splitlines())
data = json.loads(re.sub(r",(\s*[}\]])", r"\1", stripped))
missing = [e["id"] for e in data if not e.get("icon")]
if missing:
    print("entries with no icon: " + ", ".join(missing))
    sys.exit(1)
PYCHECK
  fail 'some menu entries lost their icon'

# Rows that descend get a chevron; rows reporting state get a tick, and a tick
# outranks a chevron. Suffixes are padded into a column of their own.
LMENU_MENU="$menu" LMENU_EXTENSIONS=/nonexistent LMENU_PARSER="$parser" \
  "$cli" --dry-run-display trigger >"$test_root/trigger.out"
grep -Eq '^.*  Capture +›$' "$test_root/trigger.out" ||
  fail 'the Capture submenu row has no chevron'
grep -q 'Emoji' "$test_root/trigger.out" || fail 'the Trigger menu lost its Emoji row'
grep -q 'Emoji.*›' "$test_root/trigger.out" &&
  fail 'a leaf row was given a chevron'

# Every chevron in a view must land in the same column.
awk '/›/ { print index($0, "›") }' "$test_root/trigger.out" | sort -u \
  >"$test_root/chevron-cols.out"
[[ $(grep -c . "$test_root/chevron-cols.out") == 1 ]] ||
  fail 'chevrons do not line up in a single column'

# A ticked row shows a tick, not a chevron, even though it also descends.
LMENU_MENU="$menu" LMENU_EXTENSIONS=/nonexistent LMENU_PARSER="$parser" \
  "$cli" --dry-run-display trigger.toggle >"$test_root/toggle-suffix.out"
grep -q '›' "$test_root/toggle-suffix.out" &&
  fail 'leaf toggle rows were given chevrons'

# Transcode moved to the Trigger root, so it must no longer sit under Capture.
LMENU_MENU="$menu" LMENU_EXTENSIONS=/nonexistent python3 "$parser" rows trigger.capture \
  >"$test_root/capture.out"
grep -Fq 'trigger.capture.transcode' "$test_root/capture.out" &&
  fail 'Transcode is still duplicated inside Capture'
# The route is guarded by zbarimg. Supply the tool for this routing check so
# an undeployed CI machine doesn't hide the row before it can be resolved.
mkdir -p "$test_root/qr-bin"
printf '#!/usr/bin/env bash\nexit 0\n' >"$test_root/qr-bin/zbarimg"
chmod +x "$test_root/qr-bin/zbarimg"
[[ $(PATH="$test_root/qr-bin:$PATH" LMENU_MENU="$menu" LMENU_EXTENSIONS=/nonexistent python3 "$parser" \
  resolve trigger.capture trigger.capture.qr) == $'leaf\t~/.config/hypr/scripts/capture/capture.sh qr' ]] ||
  fail 'QR Code does not dispatch through the QR capture helper'
printf '#!/usr/bin/env bash\nexit 0\n' >"$test_root/qr-bin/magick"
chmod +x "$test_root/qr-bin/magick"
[[ $(PATH="$test_root/qr-bin:$PATH" LMENU_MENU="$menu" LMENU_EXTENSIONS=/nonexistent python3 "$parser" \
  resolve trigger.capture trigger.capture.frame) == $'leaf\t~/.config/hypr/scripts/capture/capture.sh screenshot region --frame' ]] ||
  fail 'Framed screenshot does not dispatch through capture.sh --frame'

# The list theme exists; the rofi checks below make sure it parses.
lmenu_theme="$repo_root/rofi/.config/rofi/lmenu.rasi"
[[ -f $lmenu_theme ]] || fail 'the lmenu list theme is missing'

# Rofi only renders -p when the inputbar contains the prompt widget. Without it
# every menu silently shows the entry placeholder instead of its title.
if command -v rofi >/dev/null; then
  rofi -theme "$lmenu_theme" -dump-theme 2>/dev/null |
    sed -n '/^[[:space:]]*inputbar {/,/^[[:space:]]*}/p' |
    grep -q '"prompt"' ||
    fail 'the inputbar has no prompt widget, so menu titles will not be shown'
fi
if command -v rofi >/dev/null; then
  rofi -theme "$lmenu_theme" -dump-theme >/dev/null 2>&1 ||
    fail 'rofi cannot parse the lmenu theme'
fi

# Backspace walks back up the tree. parent_route drives that, so check the
# mapping directly first.
parent_of() {
  LMENU_MENU="$menu" LMENU_EXTENSIONS=/nonexistent LMENU_PARSER="$parser" \
    "$cli" parent "$1"
}
[[ $(parent_of trigger.capture.record) == trigger.capture ]] ||
  fail 'a three-deep route does not step back one level'
[[ $(parent_of style.theme) == style ]] || fail 'a two-deep route does not step back to its section'
[[ -z $(parent_of trigger) ]] || fail 'a top-level section does not step back to the root'
[[ -z $(parent_of '') ]] || fail 'the root reports a parent'

# Drive the real navigation loop with a stand-in rofi, so the back behaviour is
# exercised rather than inferred. The stand-in records its arguments and exits
# with the status rofi uses for the custom-1 keybinding.
fake_rofi="$test_root/fake-rofi"
cat >"$fake_rofi" <<'FAKE'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$FAKE_LOG"
cat >/dev/null
# Cap the rounds. Without this a navigation bug that never terminates - say
# the root failing to close - hangs the suite instead of failing it.
if (($(grep -c . "$FAKE_LOG") > 12)); then
  exit 1
fi
exit "${FAKE_EXIT:-10}"
FAKE
chmod +x "$fake_rofi"

run_menu() {
  local start=$1 exit_code=$2
  : >"$test_root/rofi.log"
  FAKE_LOG="$test_root/rofi.log" FAKE_EXIT="$exit_code" \
  XDG_STATE_HOME="$test_root/state" ROFI="$fake_rofi" \
  LMENU_MENU="$menu" LMENU_EXTENSIONS=/nonexistent LMENU_PARSER="$parser" \
    "$cli" summon "$start" >/dev/null 2>&1 || true
  grep -c . "$test_root/rofi.log"
}

# Backspace from three levels down walks up one view at a time, then closes.
[[ $(run_menu trigger.capture 10) == 3 ]] ||
  fail 'Backspace does not walk back up one level at a time'
grep -q -- '-p Capture' "$test_root/rofi.log" || fail 'the walk back did not start at Capture'
grep -q -- '-p Trigger' "$test_root/rofi.log" || fail 'the walk back did not pass through Trigger'
grep -q -- '-p Menu' "$test_root/rofi.log" || fail 'the walk back did not reach the root menu'

# Backspace at the root closes the menu instead of reopening it.
[[ $(run_menu '' 10) == 1 ]] || fail 'Backspace at the root does not close the menu'

# Escape still cancels outright, from any depth.
[[ $(run_menu trigger.capture 1) == 1 ]] || fail 'cancelling does not close the menu'

# Backspace must be rebound off character deletion, or rofi refuses the
# duplicate binding; Shift+Backspace and Ctrl+H keep deleting.
grep -q -- '-kb-custom-1 BackSpace' "$test_root/rofi.log" ||
  fail 'Backspace is not bound to the back action'
grep -q -- '-kb-remove-char-back Shift+BackSpace,Control+h' "$test_root/rofi.log" ||
  fail 'character deletion was not moved off plain Backspace'

# Search reaches into submenus: a view lists its own rows first, then every row
# nested below it with a breadcrumb, skipping anything browsing could not reach.
cat >"$test_root/search.jsonc" <<'JSON'
[
  { "id": "s", "label": "Section" },
  { "id": "s.sub", "label": "Sub", "aliases": ["nested"] },
  { "id": "s.sub.deep", "label": "Deep", "aliases": ["buried"],
    "description": "Two levels down", "action": "true" },
  { "id": "s.gone", "label": "Gone", "when": "false" },
  { "id": "s.gone.child", "label": "Orphaned", "action": "true" },
  { "id": "s.dim", "label": "Dim", "disabled": "true" },
  { "id": "s.dim.child", "label": "Unreachable", "action": "true" },
  { "id": "s.fonts", "label": "Fonts", "provider": "fonts" },
  { "id": "s.leaf", "label": "Leaf", "action": "true" }
]
JSON
LMENU_MENU="$test_root/search.jsonc" LMENU_EXTENSIONS=/nonexistent \
  python3 "$parser" rows s >"$test_root/search.out"
mapfile -t search_ids < <(grep -v '^#' "$test_root/search.out" | cut -f4)
[[ ${search_ids[*]} == 's.sub s.dim s.fonts s.leaf s.sub.deep' ]] ||
  fail "the search view has the wrong rows or order: ${search_ids[*]}"
grep -qx '#direct:4' "$test_root/search.out" ||
  fail 'the search view miscounts its own rows'
grep -Pq '^\tDeep\t\ts\.sub\.deep\tSub\tburied Two levels down$' "$test_root/search.out" ||
  fail 'a nested row lacks its breadcrumb or its hidden search terms'
grep -Pq '\tSub\t›\ts\.sub\t\tnested$' "$test_root/search.out" ||
  fail 'a direct row lost its chevron or its aliases'
[[ $(LMENU_MENU="$test_root/search.jsonc" LMENU_EXTENSIONS=/nonexistent \
  python3 "$parser" resolve s s.sub.deep) == $'leaf\ttrue' ]] ||
  fail 'a nested search row does not resolve to its action'
LMENU_MENU="$test_root/search.jsonc" LMENU_EXTENSIONS=/nonexistent \
  python3 "$parser" rows '' >"$test_root/search-root.out"
grep -Pq '\tDeep\t\ts\.sub\.deep\tSection / Sub\t' "$test_root/search-root.out" ||
  fail 'the root does not search two levels down'

# The CLI hands rofi the hidden terms as a row option and sizes the list to the
# view's own rows, so nested rows only show once the search filters.
cat >"$fake_rofi" <<'FAKE'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$FAKE_LOG"
cat >"$FAKE_INPUT"
exit 1
FAKE
: >"$test_root/rofi.log"
FAKE_LOG="$test_root/rofi.log" FAKE_INPUT="$test_root/rofi.in" \
XDG_STATE_HOME="$test_root/state" ROFI="$fake_rofi" \
LMENU_MENU="$test_root/search.jsonc" LMENU_EXTENSIONS=/nonexistent LMENU_PARSER="$parser" \
  "$cli" summon s >/dev/null 2>&1 || true
grep -q -- ' -l 4\b' "$test_root/rofi.log" ||
  fail 'the list is not sized to the view'"'"'s own rows'
grep -Faq $'Deep   Sub\0meta\x1fburied Two levels down' "$test_root/rofi.in" ||
  fail 'rofi was not given the nested row with its hidden search terms'
LMENU_MENU="$test_root/search.jsonc" LMENU_EXTENSIONS=/nonexistent LMENU_PARSER="$parser" \
  "$cli" --dry-run-display s >"$test_root/search-display.out"
grep -qx 'Leaf' "$test_root/search-display.out" ||
  fail 'a direct row picked up padding from a nested label'

# rofi 2.0 reads its input synchronously whenever -no-custom is given, which
# would hold the window back until every nested guard had run.
grep -q -- '-no-custom' "$test_root/rofi.log" &&
  fail 'rofi was given -no-custom, which forces it to wait for every row'

# The feed puts the view's own rows on the wire before evaluating anything
# nested, so a slow nested guard cannot delay the menu opening.
cat >"$test_root/slow.jsonc" <<'JSON'
[
  { "id": "a", "label": "Alpha" },
  { "id": "a.slow", "label": "Slow", "when": "sleep 3", "action": "true" },
  { "id": "b", "label": "Beta", "action": "true" }
]
JSON
exec {slow_fd}< <(LMENU_MENU="$test_root/slow.jsonc" LMENU_EXTENSIONS=/nonexistent \
  python3 "$parser" feed '' "$test_root/slow.view")
slow_pid=$!
slow_lines=()
for _ in 1 2 3; do
  IFS= read -r -t 1 -u "$slow_fd" line || fail 'the view waited on a nested guard before drawing'
  slow_lines+=("$line")
done
exec {slow_fd}<&-
kill "$slow_pid" 2>/dev/null || true
[[ ${slow_lines[0]} == $'Menu\t2\t1' ]] ||
  fail "the feed header is not title, direct count and nested flag: ${slow_lines[0]}"
[[ ${slow_lines[2]} == Beta ]] || fail 'the feed did not stream the direct rows first'

# Picking a row maps rofi's index back through the recorded view, so a nested
# submenu opens at its own route, and unmatched custom text redraws the view.
cat >"$fake_rofi" <<'FAKE'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$FAKE_LOG"
cat >/dev/null
round=$(grep -c . "$FAKE_LOG")
reply=$(sed -n "${round}p" "$FAKE_REPLIES")
[[ -n $reply ]] || exit 1
printf '%s\n' "${reply#* }"
exit "${reply%% *}"
FAKE
# Root rows are Section, then nested Sub (1) and Deep (2) beneath it.
printf '%s\n' '0 -1' '0 1' '1 x' >"$test_root/replies"
: >"$test_root/rofi.log"
FAKE_LOG="$test_root/rofi.log" FAKE_REPLIES="$test_root/replies" \
XDG_STATE_HOME="$test_root/state" ROFI="$fake_rofi" \
LMENU_MENU="$test_root/search.jsonc" LMENU_EXTENSIONS=/nonexistent LMENU_PARSER="$parser" \
  "$cli" summon '' >/dev/null 2>&1 || true
mapfile -t prompts < <(grep -o -- '-p [A-Za-z]*' "$test_root/rofi.log")
[[ ${prompts[*]} == '-p Menu -p Menu -p Sub' ]] ||
  fail "custom text did not redraw, or a nested pick opened the wrong view: ${prompts[*]}"

# A second press of the toggle closes the menu - rofi included. Killing only
# the lmenu process used to orphan rofi, which then held rofi's single-instance
# lock so the key did nothing until that stray window was dismissed by hand.
hold_rofi="$test_root/hold-rofi"
cat >"$hold_rofi" <<'FAKE'
#!/usr/bin/env bash
printf '%s\n' "$$" >"$HOLD_PID"
cat >/dev/null
exec sleep 30
FAKE
chmod +x "$hold_rofi"

toggle() {
  HOLD_PID="$test_root/hold.pid" \
  XDG_STATE_HOME="$test_root/toggle-state" ROFI="$hold_rofi" \
  LMENU_MENU="$menu" LMENU_EXTENSIONS=/nonexistent LMENU_PARSER="$parser" \
    "$cli" toggle
}

rm -f -- "$test_root/hold.pid"
toggle >/dev/null 2>&1 &
first=$!
for _ in $(seq 50); do [[ -s $test_root/hold.pid ]] && break; sleep 0.1; done
[[ -s $test_root/hold.pid ]] || fail 'the toggle never opened rofi'
held=$(<"$test_root/hold.pid")
kill -0 "$held" 2>/dev/null || fail 'the stand-in rofi is not running'

toggle >/dev/null 2>&1 || fail 'the second toggle failed'
for _ in $(seq 20); do kill -0 "$held" 2>/dev/null || break; sleep 0.1; done
if kill -0 "$held" 2>/dev/null; then
  kill "$held" 2>/dev/null || true
  fail 'closing the menu left rofi running'
fi
wait "$first" 2>/dev/null || true
[[ ! -e $test_root/toggle-state/lmenu/instance.pid ]] || fail 'closing left the pid file behind'
[[ ! -e $test_root/toggle-state/lmenu/route ]] || fail 'closing left the route file behind'

# A stale pid file naming a live process that is not lmenu is ignored, not
# killed: the toggle opens the menu instead of "closing" a stranger.
# Its command line contains lmenu, but it is not the menu script.
bash -c 'sleep 30 & wait' unrelated-lmenu-task &
stranger=$!
mkdir -p "$test_root/toggle-state/lmenu"
printf '%s' "$stranger" >"$test_root/toggle-state/lmenu/instance.pid"
printf '' >"$test_root/toggle-state/lmenu/route"
rm -f -- "$test_root/hold.pid"
toggle >/dev/null 2>&1 &
second=$!
for _ in $(seq 50); do [[ -s $test_root/hold.pid ]] && break; sleep 0.1; done
kill -0 "$stranger" 2>/dev/null || fail 'a stale pid file got an unrelated process killed'
[[ -s $test_root/hold.pid ]] || fail 'a stale pid file stopped the menu from opening'
toggle >/dev/null 2>&1 || true
wait "$second" 2>/dev/null || true
pkill -P "$stranger" 2>/dev/null || true
kill "$stranger" 2>/dev/null || true
printf 'ok: toggling closes rofi with the menu, and a stale pid is left alone\n'

# Live captions: the installer shows until the model is there, then a toggle
# that is ticked while the daemon's control FIFO exists. The menu guard names
# the model directory, so it must match the one voice-captions installs.
model_name=$(sed -n 's/^MODEL_NAME = "\(.*\)"$/\1/p' "$repo_root/systemd/.local/bin/voice-captions")
[[ -n $model_name ]] || fail 'could not read MODEL_NAME from voice-captions'
grep -Fq "voice-captions/models/$model_name/tokens.txt" "$menu" ||
  fail "the live captions guards do not name the installed model $model_name"
(
export HOME="$test_root/captions-home" XDG_RUNTIME_DIR="$test_root/captions-run"
mkdir -p "$HOME/.local/bin" "$XDG_RUNTIME_DIR"
printf '#!/bin/bash\nexit 0\n' >"$HOME/.local/bin/voice-captions"
chmod +x "$HOME/.local/bin/voice-captions"
captions_rows() {
  LMENU_MENU="$menu" LMENU_EXTENSIONS=/nonexistent python3 "$parser" --dry-run setup.voice-dictation |
    grep -F 'captions'
}
rows=$(captions_rows)
grep -Fq 'Install live captions' <<<"$rows" || fail 'the captions installer is not offered before install'
grep -Fq 'setup.voice-dictation.live-captions' <<<"$rows" && fail 'the captions toggle shows before install'
mkdir -p "$HOME/.local/share/voice-captions/models/$model_name"
: >"$HOME/.local/share/voice-captions/models/$model_name/tokens.txt"
rows=$(captions_rows)
grep -Fq 'Install live captions' <<<"$rows" && fail 'the captions installer still shows after install'
grep -Fq 'setup.voice-dictation.live-captions' <<<"$rows" || fail 'the captions toggle is missing after install'
grep -Pq 'Live captions\t✓' <<<"$rows" && fail 'live captions are ticked with no daemon'
mkdir -p "$XDG_RUNTIME_DIR/voice-captions" && mkfifo "$XDG_RUNTIME_DIR/voice-captions/control"
grep -Pq 'Live captions\t✓' <<<"$(captions_rows)" ||
  fail 'live captions are not ticked while the daemon runs'
)
printf 'ok: live captions menu follows install and daemon state\n'

# Package guards: the exact positive `pacman -Q <name>` checks share one
# `pacman -Qq`; every other guard still runs as written, and any failure of the
# inventory falls back to the per-guard checks with the same answers.
(
pkg_dir="$test_root/pkg"
mkdir -p "$pkg_dir/bin" "$pkg_dir/min"
cat >"$pkg_dir/bin/pacman" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$PACMAN_STUB_LOG"
case $1 in
  -Qq)
    [[ -z ${PACMAN_STUB_FAIL_QQ:-} ]] || exit 1
    [[ -z ${PACMAN_STUB_QQ_STDERR:-} ]] || printf 'warning \377\n' >&2
    cat "$PACMAN_STUB_INVENTORY"
    [[ -z ${PACMAN_STUB_QQ_BADOUT:-} ]] || printf 'bad\377\n' ;;
  -Q) grep -Fxq -- "$2" "$PACMAN_STUB_INVENTORY" ;;
  *) exit 0 ;;
esac
SH
chmod +x "$pkg_dir/bin/pacman"
for tool in bash python3; do ln -s "$(command -v "$tool")" "$pkg_dir/min/$tool"; done
cat >"$pkg_dir/menu.jsonc" <<'JSON'
[
  { "id": "p", "label": "Packages" },
  { "id": "p.a", "label": "A", "when": "pacman -Q pkg-a >/dev/null 2>&1", "action": "true" },
  { "id": "p.a2", "label": "A again", "when": "pacman -Q pkg-a >/dev/null 2>&1", "action": "true" },
  { "id": "p.a3", "label": "A ticked", "checked": "pacman -Q pkg-a >/dev/null 2>&1", "action": "true" },
  { "id": "p.b", "label": "B", "when": "pacman -Q lib32-glibc >/dev/null 2>&1", "action": "true" },
  { "id": "p.c", "label": "C", "when": "pacman -Q gtk2+ >/dev/null 2>&1", "action": "true" },
  { "id": "p.d", "label": "D", "when": "pacman -Q python-a.b >/dev/null 2>&1", "action": "true" },
  { "id": "p.opt", "label": "Option", "when": "pacman -Q --help >/dev/null 2>&1", "action": "true" },
  { "id": "p.and", "label": "And", "when": "pacman -Q pkg-a >/dev/null 2>&1 && true", "action": "true" },
  { "id": "p.neg", "label": "Neg", "when": "! pacman -Q pkg-a >/dev/null 2>&1", "action": "true" },
  { "id": "p.orphans", "label": "Orphans", "when": "[[ -n $(pacman -Qtdq 2>/dev/null) ]]", "action": "true" }
]
JSON
dump_packages() { # <menu> <inventory> [PATH] -> dump JSON on stdout, calls in $pkg_dir/log
  : >"$pkg_dir/log"
  PACMAN_STUB_LOG="$pkg_dir/log" PACMAN_STUB_INVENTORY="$2" PATH="${3:-$pkg_dir/bin:$PATH}" \
    LMENU_MENU="$1" LMENU_EXTENSIONS=/nonexistent python3 "$parser" dump
}
row_ids() { jq -r '[.entries[].id] | join(" ")' <<<"$1"; }
calls() { grep -c "$1" "$pkg_dir/log" || true; }

printf 'pkg-a\ngtk2+\nunrelated\n' >"$pkg_dir/mixed"
printf 'pkg-a\nlib32-glibc\ngtk2+\npython-a.b\n' >"$pkg_dir/all"
: >"$pkg_dir/none"
for inventory in mixed all none; do
  batched=$(dump_packages "$pkg_dir/menu.jsonc" "$pkg_dir/$inventory")
  [[ $(calls '^-Qq$') == 1 ]] || fail "$inventory: package guards did not share one pacman -Qq"
  for name in lib32-glibc 'gtk2+' python-a.b; do
    [[ $(calls "^-Q ${name//+/\\+}\$") == 0 ]] ||
      fail "$inventory: $name still ran its own pacman -Q"
  done
  # Arbitrary guards are untouched: one run each, written as before.
  [[ $(calls '^-Q pkg-a$') == 2 && $(calls '^-Q --help$') == 1 && $(calls '^-Qtdq$') == 1 ]] ||
    fail "$inventory: arbitrary guards were batched or dropped"
  fallback=$(PACMAN_STUB_FAIL_QQ=1 dump_packages "$pkg_dir/menu.jsonc" "$pkg_dir/$inventory")
  [[ $(calls '^-Q lib32-glibc$') == 1 ]] || fail "$inventory: a failed inventory did not fall back"
  [[ $batched == "$fallback" ]] || fail "$inventory: batched and per-guard dumps differ"
  case $inventory in
    mixed) want='p p.a p.a2 p.a3 p.c p.and' ;;
    all) want='p p.a p.a2 p.a3 p.b p.c p.d p.and' ;;
    none) want='p p.a3 p.neg' ;;
  esac
  [[ $(row_ids "$batched") == "$want" ]] ||
    fail "$inventory: visible rows were [$(row_ids "$batched")], want [$want]"
  [[ $(jq -r '[.entries[] | select(.checked) | .id] | join(" ")' <<<"$batched") == \
    $([[ $inventory == none ]] || printf p.a3) ]] ||
    fail "$inventory: a shared package guard did not tick its row"
done

# A malformed diagnostic is ignored; a malformed inventory falls back per guard.
noisy=$(PACMAN_STUB_QQ_STDERR=1 dump_packages "$pkg_dir/menu.jsonc" "$pkg_dir/mixed")
[[ $(calls '^-Qq$') == 1 && $(calls '^-Q lib32-glibc$') == 0 ]] ||
  fail 'a malformed pacman diagnostic stopped the shared inventory'
[[ $(row_ids "$noisy") == 'p p.a p.a2 p.a3 p.c p.and' ]] || fail 'a malformed diagnostic changed the rows'
garbled=$(PACMAN_STUB_QQ_BADOUT=1 dump_packages "$pkg_dir/menu.jsonc" "$pkg_dir/mixed")
[[ $(calls '^-Q lib32-glibc$') == 1 ]] || fail 'a malformed inventory did not fall back'
[[ $(row_ids "$garbled") == 'p p.a p.a2 p.a3 p.c p.and' ]] || fail 'a malformed inventory changed the rows'

# No pacman at all: nothing is installed, and the dump still renders.
missing=$(dump_packages "$pkg_dir/menu.jsonc" "$pkg_dir/all" "$pkg_dir/min")
[[ $(row_ids "$missing") == 'p p.a3 p.neg' ]] || fail 'missing pacman did not read as nothing installed'

# One package guard saves nothing, so it keeps its own check.
cat >"$pkg_dir/single.jsonc" <<'JSON'
[
  { "id": "s", "label": "Single" },
  { "id": "s.a", "label": "A", "when": "pacman -Q pkg-a >/dev/null 2>&1", "action": "true" }
]
JSON
single=$(dump_packages "$pkg_dir/single.jsonc" "$pkg_dir/all")
[[ $(calls '^-Qq$') == 0 && $(calls '^-Q pkg-a$') == 1 ]] || fail 'a lone package guard was batched'
[[ $(row_ids "$single") == 's s.a' ]] || fail 'a lone package guard changed its row'

# Many guards, still one inventory call.
{
  printf '[{ "id": "m", "label": "Many" }'
  for i in $(seq 1 40); do
    printf ',\n  { "id": "m.p%s", "label": "P%s", "when": "pacman -Q pkg-%s >/dev/null 2>&1", "action": "true" }' "$i" "$i" "$i"
  done
  printf '\n]\n'
} >"$pkg_dir/many.jsonc"
seq 1 2 40 | sed 's/^/pkg-/' >"$pkg_dir/odd"
many=$(dump_packages "$pkg_dir/many.jsonc" "$pkg_dir/odd")
[[ $(wc -l <"$pkg_dir/log") == 1 && $(calls '^-Qq$') == 1 ]] ||
  fail "40 package guards made $(wc -l <"$pkg_dir/log") pacman calls, not 1"
[[ $(jq '.entries | length' <<<"$many") == 21 ]] || fail '40 package guards showed the wrong rows'
)
printf 'ok: package guards share one pacman inventory and fall back safely\n'

printf 'ok\n'
