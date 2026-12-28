#!/usr/bin/env bash
# `toggles-menu.sh check <item> <on|off>` answers one question with one probe.
# The shipped lmenu guards used to run `status | jq -e '.item == "on"'`, which
# recomputes all seven toggles for every guard. These fixtures prove the new
# query gives the same answer as that pipeline (mixed states, failing and
# missing helpers, freshness, env overrides), asks only one helper, and that
# the real lmenu parser ticks and hides the same rows.
set -euo pipefail

repo_root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
scripts="$repo_root/hypr/.config/hypr/scripts"
toggles="$scripts/toggles-menu.sh"
parser="$repo_root/menu/.config/lmenu/lmenu-parse.py"
menu="$repo_root/menu/.config/lmenu/menu.jsonc"
test_root=$(mktemp -d -t toggles-check-test.XXXXXX)
trap 'rm -rf -- "$test_root"' EXIT

fail() {
  printf 'FAIL: %s\n' "$1" >&2
  exit 1
}

for tool in jq python3; do
  command -v "$tool" >/dev/null 2>&1 || {
    printf 'skip: %s is not installed\n' "$tool"
    exit 0
  }
done

fx="$test_root/fx"
bin="$test_root/bin"
home="$test_root/home"
mkdir -p "$fx" "$bin" "$home/.config/hypr" "$home/.local/bin" "$home/.local/state"
ln -s "$scripts" "$home/.config/hypr/scripts"
: >"$fx/calls"

# A stand-in helper. Its answer comes from fixture files, so a test flips a
# state between two calls: <name>-on (reports on), <name>-fail (exits 1), <name>-out (fixed output),
# <name>-slow (holds the call for that many seconds). Every call is logged.
stub() {
  local name=$1 on_output=$2 off_output=$3
  cat >"$bin/$name" <<SH
#!/usr/bin/env bash
printf '%s %s\n' '$name' "\$*" >>"$fx/calls"
[[ -e "$fx/$name-slow" ]] && sleep "\$(<"$fx/$name-slow")"
[[ -e "$fx/$name-fail" ]] && exit 1
[[ -e "$fx/$name-out" ]] && { cat "$fx/$name-out"; exit 0; }
if [[ -e "$fx/$name-on" ]]; then printf '%s\n' '$on_output'; else printf '%s\n' '$off_output'; fi
SH
  chmod +x "$bin/$name"
}

stub notificationctl '{"dnd":true}' '{"dnd":false}'
stub desktop-mode '{"observed":true}' '{"observed":false}'
stub toggle-screensaver 'screensaver: on' 'screensaver: off'
stub quickshell '{"visible":true}' '{"visible":false}'
# No touchpad listed reads off (status) and hides the row (its `when` guard).
# A listed touchpad reads on: state()'s `.enabled // true` maps false to true.
stub hyprctl '{"touchpads":[{"enabled":true}]}' '{"touchpads":[]}'
# `pgrep -x hypridle` succeeds only while the fixture says the daemon runs.
cat >"$bin/pgrep" <<SH
#!/usr/bin/env bash
printf 'pgrep %s\n' "\$*" >>"$fx/calls"
[[ -e "$fx/pgrep-on" ]]
SH
chmod +x "$bin/pgrep"
ln -s "$bin/toggle-screensaver" "$home/.local/bin/toggle-screensaver"

export PATH="$bin:$PATH"
export HOME="$home"
export XDG_STATE_HOME="$home/.local/state"
export HYPRCTL="$bin/hyprctl"
export NOTIFICATIONCTL="$bin/notificationctl"
export DESKTOP_MODE_EXECUTABLE="$bin/desktop-mode"
export TOGGLE_SCREENSAVER_EXECUTABLE="$bin/toggle-screensaver"
export QUICKSHELL="$bin/quickshell"
export NIGHT_LIGHT_STATE_FILE="$fx/night-light-on"

items=(nightlight dnd stay-awake screensaver touchpad suspend bar)
flag_of() {
  case $1 in
    nightlight) printf 'night-light-on' ;;
    dnd) printf 'notificationctl-on' ;;
    stay-awake) printf 'desktop-mode-on' ;;
    screensaver) printf 'toggle-screensaver-on' ;;
    touchpad) printf 'hyprctl-on' ;;
    suspend) printf 'pgrep-on' ;;
    bar) printf 'quickshell-on' ;;
  esac
}
set_item() { # <item> <on|off>
  if [[ $2 == on ]]; then : >"$fx/$(flag_of "$1")"; else rm -f "$fx/$(flag_of "$1")"; fi
}
reset_fx() {
  rm -f "$fx"/*-on "$fx"/*-fail "$fx"/*-slow "$fx"/*-out
  : >"$fx/calls"
}
# The pipeline every shipped guard used before.
old_guard() { # <item> <on|off>
  "$toggles" status | jq -e --arg item "$1" --arg want "$2" '.[$item] == $want' >/dev/null
}
new_guard() { "$toggles" check "$1" "$2"; }
same_answer() { # <label> <item> <on|off>
  local old=0 new=0
  old_guard "$2" "$3" || old=$?
  new_guard "$2" "$3" || new=$?
  [[ $old == "$new" ]] || fail "$1: status pipeline says $old, check says $new ($2 $3)"
}

# --- every item, both questions, over mixed fixture states ------------------
combos=0
for mask in 0 42 85 127; do
  reset_fx
  for i in "${!items[@]}"; do
    if (((mask >> i) & 1)); then set_item "${items[i]}" on; fi
  done
  for item in "${items[@]}"; do
    for want in on off; do
      same_answer "mixed mask $mask" "$item" "$want"
      combos=$((combos + 1))
    done
  done
done
printf 'ok   check == status pipeline over %d mixed combinations\n' "$combos"

# --- on is on, off is off, and they are exclusive ---------------------------
reset_fx
set_item dnd on
new_guard dnd on || fail 'dnd on was not reported on'
new_guard dnd off && fail 'dnd on was also reported off'
new_guard bar off || fail 'a bar that is off was not reported off'
new_guard bar on && fail 'a bar that is off was reported on'

# --- check asks one helper; status asks them all ----------------------------
reset_fx
set_item dnd on
new_guard dnd on
[[ $(<"$fx/calls") == 'notificationctl status --json' ]] ||
  fail "check dnd should call only notificationctl, called: $(tr '\n' ';' <"$fx/calls")"
: >"$fx/calls"
new_guard nightlight on || true
[[ ! -s $fx/calls ]] || fail 'check nightlight called a desktop helper'
: >"$fx/calls"
"$toggles" status >/dev/null
for helper in notificationctl desktop-mode toggle-screensaver hyprctl pgrep quickshell; do
  grep -q "^$helper " "$fx/calls" || fail "status no longer asks $helper"
done
printf 'ok   check asks one helper, status still asks all\n'

# --- status keeps its full JSON ---------------------------------------------
reset_fx
set_item nightlight on
set_item bar on
"$toggles" status | jq -e '
  keys == ["bar","dnd","nightlight","screensaver","stay-awake","suspend","touchpad"]
  and .nightlight == "on" and .bar == "on" and .dnd == "off"' >/dev/null ||
  fail 'status lost keys or values'
printf 'ok   status output unchanged\n'

# --- failed and missing helpers read as off, never as an error --------------
reset_fx
set_item dnd on
: >"$fx/notificationctl-fail"
new_guard dnd off || fail 'a failing helper was not reported off'
new_guard dnd on && fail 'a failing helper was reported on'
same_answer 'failing helper' dnd off
same_answer 'failing helper' dnd on
NOTIFICATIONCTL="$test_root/missing" new_guard dnd off || fail 'a missing helper was not reported off'
NOTIFICATIONCTL="$test_root/missing" new_guard dnd on && fail 'a missing helper was reported on'
# Recovery: the helper answers again, the next call sees it with no cache.
rm -f "$fx/notificationctl-fail"
new_guard dnd on || fail 'a recovered helper was still reported off'
printf 'ok   failed and missing helpers read off; recovery is immediate\n'

# --- an unknown item or state is an error, not "off" ------------------------
rc=0; "$toggles" check nope on 2>/dev/null || rc=$?
[[ $rc == 2 ]] || fail "an unknown item exited $rc, not 2"
rc=0; "$toggles" check nope off 2>/dev/null || rc=$?
[[ $rc == 2 ]] || fail "an unknown item asked for off exited $rc, not 2"
rc=0; "$toggles" check dnd maybe 2>/dev/null || rc=$?
[[ $rc == 2 ]] || fail "an unknown state exited $rc, not 2"
rc=0; "$toggles" check 2>/dev/null || rc=$?
[[ $rc == 2 ]] || fail "check with no arguments exited $rc, not 2"

# Exactly two operands, rejected before any helper runs, even when the answer
# would otherwise be true (an absent helper reads off) or a helper is present.
reset_fx
set_item dnd on
touch "$NIGHT_LIGHT_STATE_FILE"
arity_cases=(
  'dnd'
  'dnd on extra'
  'dnd off extra'
  'dnd on off'
  'dnd on extra more'
  ''
  'dnd off ""'
)
for spec in "${arity_cases[@]}"; do
  eval "set -- $spec"
  for helper in "$NOTIFICATIONCTL" "$test_root/missing"; do
    : >"$fx/calls"
    rc=0; NOTIFICATIONCTL=$helper "$toggles" check "$@" 2>"$test_root/arity.err" || rc=$?
    [[ $rc == 2 ]] || fail "check with $# operands ($spec) exited $rc, not 2"
    [[ ! -s $fx/calls ]] || fail "check with $# operands ($spec) probed: $(tr '\n' ';' <"$fx/calls")"
    grep -q '^usage:' "$test_root/arity.err" || fail "check with $# operands ($spec) printed no usage"
  done
done
printf 'ok   check demands exactly two operands before any probe\n'
# Valid calls keep their answers beside the arity rule.
NOTIFICATIONCTL="$test_root/missing" new_guard dnd off || fail 'valid check dnd off changed'
new_guard dnd on || fail 'valid check dnd on changed'

# --- jq missing: neither answer may be true (status | jq -e failed too) -----
nojq="$test_root/nojq"
mkdir -p "$nojq"
for tool in bash env dirname grep pgrep cat sleep; do
  src=$(PATH="$bin:/usr/bin:/bin" command -v "$tool") && ln -s "$src" "$nojq/$tool"
done
reset_fx
for want in on off; do
  rc=0; PATH="$nojq" "$BASH" "$toggles" check dnd "$want" 2>/dev/null || rc=$?
  [[ $rc == 1 ]] || fail "check dnd $want exited $rc without jq"
  rc=0; PATH="$nojq" "$BASH" "$toggles" check nope "$want" 2>/dev/null || rc=$?
  [[ $rc == 2 ]] || fail "unknown item exited $rc without jq"
done
printf 'ok   missing jq keeps both answers false\n'

# --- probes read the helper's whole output (pipefail + grep race) ----------
# A match followed by a lot more output used to risk SIGPIPE on the helper
# (grep -q exits early), which pipefail then read as "off". Producer failures
# and non-exact lines must still read off.
screensaver_case() { # <label> <want-state> <script body>
  local alt="$test_root/screensaver-$1"
  printf '#!/usr/bin/env bash\n%s\n' "$3" >"$alt"
  chmod +x "$alt"
  local got
  got=$(TOGGLE_SCREENSAVER_EXECUTABLE="$alt" "$toggles" status | jq -r .screensaver)
  [[ $got == "$2" ]] || fail "screensaver $1: status says $got, expected $2"
  if [[ $2 == on ]]; then
    TOGGLE_SCREENSAVER_EXECUTABLE="$alt" new_guard screensaver on || fail "screensaver $1: check not on"
  else
    TOGGLE_SCREENSAVER_EXECUTABLE="$alt" new_guard screensaver off || fail "screensaver $1: check not off"
  fi
}
for round in 1 2 3 4 5; do
  screensaver_case bigoutput on "printf 'screensaver: on\\n'; head -c 400000 /dev/zero | tr '\\0' x; printf '\\n'"
done
screensaver_case producer-fails off "printf 'screensaver: on\\n'; exit 1"
screensaver_case inexact off "printf 'screensaver: online\\n'"
screensaver_case prefixed off "printf 'xscreensaver: on\\n'"
screensaver_case exact on "printf 'screensaver: on\\n'"
printf 'ok   probes consume full output; producer failures and inexact lines read off\n'

# --- freshness: a flip between two calls is seen at once --------------------
reset_fx
for round in 1 2 3; do
  set_item bar on; new_guard bar on || fail "round $round: bar on not seen"
  set_item bar off; new_guard bar on && fail "round $round: stale bar on"
  new_guard bar off || fail "round $round: bar off not seen"
done
printf 'ok   no stale answer across flips\n'

# --- overrides: the same env variables the old status honoured --------------
reset_fx
alt="$test_root/alt-desktop-mode"
printf '#!/usr/bin/env bash\nprintf %%s\\\\n %s\n' "'{\"observed\":true}'" >"$alt"
chmod +x "$alt"
DESKTOP_MODE_EXECUTABLE="$alt" new_guard stay-awake on ||
  fail 'DESKTOP_MODE_EXECUTABLE was ignored'
new_guard stay-awake on && fail 'the default helper was overridden for good'
printf 'ok   env overrides honoured\n'

# --- a slow helper delays only its own question -----------------------------
# Deterministic proof first: an unrelated check never reaches the slow helper.
# The timings are context only, since a loaded host stretches both of them.
reset_fx
printf '2' >"$fx/quickshell-slow"
start=$EPOCHREALTIME
new_guard nightlight off || fail 'nightlight off failed beside a slow bar helper'
new_guard dnd off || fail 'dnd off failed beside a slow bar helper'
new_ms=$(((${EPOCHREALTIME/./} - ${start/./}) / 1000))
grep -q '^quickshell ' "$fx/calls" && fail 'an unrelated check waited on the slow bar helper'
: >"$fx/calls"
start=$EPOCHREALTIME
old_guard dnd off || true
old_ms=$(((${EPOCHREALTIME/./} - ${start/./}) / 1000))
grep -q '^quickshell ' "$fx/calls" || fail 'the old status pipeline no longer reaches the slow helper'
((new_ms < old_ms)) || fail "unrelated checks (${new_ms} ms) were not faster than the status pipeline (${old_ms} ms)"
rm -f "$fx/quickshell-slow"
printf 'ok   slow bar helper: unrelated checks skip it (%d ms vs %d ms for status)\n' "$new_ms" "$old_ms"

# --- the shipped menu carries no status pipeline ----------------------------
grep -Fq 'toggles-menu.sh status' "$menu" &&
  fail 'menu.jsonc still has a guard that recomputes every toggle'
guards=$(grep -c 'toggles-menu.sh check ' "$menu")
((guards == 7)) || fail "expected 7 check guards in menu.jsonc, found $guards"

# --- the real parser: ticks, hidden rows, feed and dump ---------------------
export LMENU_MENU="$menu" LMENU_EXTENSIONS=/nonexistent
unset LMENU_PARSER || true
ticked() { # <rows-file> <id>: does that row carry the tick?
  awk -F'\t' -v id="$2" '$4 == id { found = 1; if ($3 == "✓") yes = 1 } END { exit !(found && yes) }' "$1"
}
present() { awk -F'\t' -v id="$2" '$4 == id { found = 1 } END { exit !found }' "$1"; }

parse_state() { # mask-name then item list that is on
  reset_fx
  local item
  for item in "$@"; do set_item "$item" on; done
  python3 "$parser" rows trigger.toggle >"$test_root/rows.toggle"
  python3 "$parser" rows setup.security.idle >"$test_root/rows.idle"
  python3 "$parser" rows system >"$test_root/rows.system"
}
expect_row() { # <file> <id> <ticked|plain>
  present "$1" "$2" || fail "row $2 is missing"
  if [[ $3 == ticked ]]; then
    ticked "$1" "$2" || fail "row $2 should be ticked"
  else
    ! ticked "$1" "$2" || fail "row $2 should not be ticked"
  fi
}

parse_state stay-awake nightlight touchpad
expect_row "$test_root/rows.toggle" trigger.toggle.stay-awake ticked
expect_row "$test_root/rows.toggle" trigger.toggle.notifications plain
expect_row "$test_root/rows.toggle" trigger.toggle.nightlight ticked
expect_row "$test_root/rows.toggle" trigger.toggle.bar plain
expect_row "$test_root/rows.toggle" trigger.toggle.touchpad ticked
expect_row "$test_root/rows.idle" setup.security.idle.stay-awake ticked
present "$test_root/rows.system" system.suspend && fail 'Suspend shows while stay awake is on'

parse_state dnd bar
expect_row "$test_root/rows.toggle" trigger.toggle.stay-awake plain
expect_row "$test_root/rows.toggle" trigger.toggle.notifications ticked
expect_row "$test_root/rows.toggle" trigger.toggle.nightlight plain
expect_row "$test_root/rows.toggle" trigger.toggle.bar ticked
present "$test_root/rows.toggle" trigger.toggle.touchpad && fail 'a missing touchpad still shows its row'
expect_row "$test_root/rows.idle" setup.security.idle.stay-awake plain
expect_row "$test_root/rows.system" system.suspend plain
printf 'ok   rows: mixed states tick and hide the right rows\n'

# A failing helper unticks only its own row; the rest keep their state.
parse_state dnd bar nightlight
: >"$fx/quickshell-fail"
python3 "$parser" rows trigger.toggle >"$test_root/rows.toggle"
expect_row "$test_root/rows.toggle" trigger.toggle.bar plain
expect_row "$test_root/rows.toggle" trigger.toggle.notifications ticked
expect_row "$test_root/rows.toggle" trigger.toggle.nightlight ticked
rm -f "$fx/quickshell-fail"
python3 "$parser" rows trigger.toggle >"$test_root/rows.toggle"
expect_row "$test_root/rows.toggle" trigger.toggle.bar ticked
printf 'ok   rows: one failing helper, then recovery\n'

# The streamed feed (what rofi shows) ticks the same rows.
parse_state dnd
: >"$fx/calls"
python3 "$parser" feed trigger.toggle "$test_root/view" >"$test_root/feed.out"
head -1 "$test_root/feed.out" | grep -a '^Toggle' >/dev/null || fail 'feed lost its header'
grep -aF 'Do not disturb' "$test_root/feed.out" | grep -aF '✓' >/dev/null || fail 'feed did not tick Do not disturb'
grep -aF 'Stay awake' "$test_root/feed.out" | grep -aF '✓' >/dev/null && fail 'feed ticked Stay awake'
if grep -q '^desktop-mode ' "$fx/calls"; then
  [[ $(grep -c '^notificationctl ' "$fx/calls") == 1 ]] ||
    fail 'the dnd guard ran its helper more than once per feed'
fi
printf 'ok   feed ticks the same rows\n'

# The whole-tree dump (background refresh) agrees and runs far fewer probes.
parse_state stay-awake bar
: >"$fx/calls"
python3 "$parser" dump >"$test_root/dump.json"
probes=$(wc -l <"$fx/calls")
jq -e '[.. | objects | select(.id? == "trigger.toggle.stay-awake")] | length > 0' \
  "$test_root/dump.json" >/dev/null || fail 'dump lost the toggle rows'
jq -r '[.. | objects | select(.id? == "trigger.toggle.bar" or .id? == "trigger.toggle.stay-awake") | .checked] | all' \
  "$test_root/dump.json" | grep -x true >/dev/null || fail 'dump did not tick the toggles that are on'
jq -r '[.. | objects | select(.id? == "trigger.toggle.notifications") | .checked] | any' \
  "$test_root/dump.json" | grep -x false >/dev/null || fail 'dump ticked a toggle that is off'
# Six distinct guards, one helper call each: dnd, stay-awake x2 (on, off),
# nightlight reads a file, bar, touchpad (guard + check), screensaver (own guard).
((probes <= 10)) || fail "dump ran $probes helper probes; the old status pipelines ran about 40"
printf 'ok   dump agrees; %d helper probes\n' "$probes"

printf 'toggles check: ok\n'
