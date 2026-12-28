#!/usr/bin/env bash
# Super+C/X/V dispatch: universal-clipboard.sh against a stub hyprctl and the real jq.
# Never touches a live window: the stub serves a fixture and logs every call.
set -euo pipefail

repo_root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
scripts=$repo_root/hypr/.config/hypr/scripts
script=$scripts/universal-clipboard.sh

fail() { printf 'FAIL: %s\n' "$1" >&2; exit 1; }
ok() { printf 'ok   %s\n' "$1"; }

command -v jq >/dev/null 2>&1 || { printf 'skip: jq not installed\n'; exit 0; }
real_jq=$(command -v jq)

test_root=$(mktemp -d -t universal-clipboard-test.XXXXXX)
trap 'rm -rf -- "$test_root"' EXIT
stubs=$test_root/bin fx=$test_root/fx
mkdir -p "$stubs" "$fx"

# hyprctl stand-in: serves $fx/activewindow.json, logs one line per call with
# every argument in <>. $fx/fail = socket down, $fx/fail-dispatch = dispatch
# dropped, $fx/next.json = focus moves to that window right after the query.
cat >"$stubs/hyprctl" <<'STUB'
#!/usr/bin/env bash
{ printf '%s' call; printf ' <%s>' "$@"; printf '\n'; } >>"$HCTL_LOG"
if [[ -e $HCTL_FX/fail ]]; then echo "Couldn't connect to socket" >&2; exit 1; fi
case ${*: -1} in
  activewindow)
    IFS= read -r -d '' out <"$HCTL_FX/activewindow.json" || true
    printf '%s' "$out"
    if [[ -e $HCTL_FX/next.json ]]; then mv -f "$HCTL_FX/next.json" "$HCTL_FX/activewindow.json"; fi ;;
  *)
    if [[ $1 == dispatch && -e $HCTL_FX/fail-dispatch ]]; then echo "dispatch dropped" >&2; exit 1; fi
    printf ok ;;
esac
STUB
# jq wrapper: counts spawns, then runs the real jq.
# JQ_FAKE=<printf format> makes it print those bytes instead (a jq that dies or misbehaves).
cat >"$stubs/jq" <<STUB
#!/usr/bin/env bash
printf x >>"\$JQ_COUNT"
if [[ -n \${JQ_FAKE-} ]]; then printf "\$JQ_FAKE"; exit "\${JQ_FAKE_RC:-0}"; fi
exec "$real_jq" "\$@"
STUB
chmod +x "$stubs/hyprctl" "$stubs/jq"
export HCTL_FX=$fx HCTL_LOG=$test_root/hctl.log JQ_COUNT=$test_root/jq.count

# win <class> <initialClass> [xwayland-json] [address] -> activewindow.json
win() {
  jq -n --arg c "$1" --arg i "$2" --argjson x "${3:-false}" --arg a "${4:-0xabc}" \
    '{address: $a, class: $c, initialClass: $i, xwayland: $x, title: "t"}' >"$fx/activewindow.json"
}
reset() { rm -f "$fx/fail" "$fx/fail-dispatch" "$fx/next.json"; }

# run <args...>: sets out, err, rc, calls (hyprctl log), jqs (jq spawns).
run() {
  : >"$HCTL_LOG"; : >"$JQ_COUNT"
  rc=0
  PATH=$stubs:$PATH "$script" "$@" >"$test_root/out" 2>"$test_root/err" </dev/null || rc=$?
  out=$(<"$test_root/out") err=$(<"$test_root/err") calls=$(<"$HCTL_LOG") jqs=$(wc -c <"$JQ_COUNT")
}
query='call <-j> <activewindow>'
chord() { # mods key address
  printf 'call <dispatch> <hl.dsp.send_shortcut({ mods = "%s", key = "%s", window = "address:%s" })>' "$1" "$2" "$3"
}
expect_calls() { # label expected
  [[ $calls == "$2" ]] || fail "$1: hyprctl calls differ
--- expected
$2
--- got
$calls"
}

# 1. GUI window and unknown classes get plain Ctrl chords.
reset
for cls in firefox org.kde.dolphin Unknown-App; do
  win "$cls" "$cls"
  run copy;  expect_calls "gui copy $cls" "$query"$'\n'"$(chord CTRL c 0xabc)"
  run cut;   expect_calls "gui cut $cls" "$query"$'\n'"$(chord CTRL x 0xabc)"
  run paste; expect_calls "gui paste $cls" "$query"$'\n'"$(chord CTRL v 0xabc)"
  [[ $rc == 0 && -z $err ]] || fail "gui paste $cls: rc=$rc err=$err"
done
ok 'GUI copy/cut/paste send Ctrl+C/X/V to the window address'

# 2. Terminals: Ctrl+Shift chords only, never Ctrl alone; cut is inert.
for pair in kitty:kitty kitty: :kitty other:kitty kitty:other; do
  win "${pair%%:*}" "${pair#*:}"
  run copy;  expect_calls "term copy $pair" "$query"$'\n'"$(chord 'CTRL SHIFT' c 0xabc)"
  run paste; expect_calls "term paste $pair" "$query"$'\n'"$(chord 'CTRL SHIFT' v 0xabc)"
  run cut;   expect_calls "term cut $pair" "$query"
  [[ $rc == 0 && -z $out ]] || fail "term cut $pair: rc=$rc out=$out"
  for action in copy paste cut; do
    run "$action"
    [[ $calls != *'mods = "CTRL",'* ]] || fail "terminal $pair $action sent Ctrl alone"
  done
done
ok 'terminal copy/paste use Ctrl+Shift, never Ctrl alone; cut sends nothing'

# 3. Empty class strings: initialClass alone still identifies a terminal.
win '' ''
run copy; expect_calls 'both classes empty' "$query"$'\n'"$(chord CTRL c 0xabc)"
run info; [[ $out == 'class=<none> initialClass=<none> xwayland=false -> gui' ]] || fail "empty info: $out"
win '' kitty
run copy; expect_calls 'empty class, kitty initialClass' "$query"$'\n'"$(chord 'CTRL SHIFT' c 0xabc)"
win kitty ''
run copy; expect_calls 'kitty class, empty initialClass' "$query"$'\n'"$(chord 'CTRL SHIFT' c 0xabc)"
printf '{"address":"0xabc"}' >"$fx/activewindow.json"
run copy; expect_calls 'missing class keys' "$query"$'\n'"$(chord CTRL c 0xabc)"
printf '{"address":"0xabc","class":null,"initialClass":null}' >"$fx/activewindow.json"
run copy; expect_calls 'null class keys' "$query"$'\n'"$(chord CTRL c 0xabc)"
ok 'empty, missing and null classes classify correctly'

# 4. Spaces, tabs and newlines survive; trailing newlines are dropped as before.
tab=$'\t' nl=$'\n'
win "my app${tab}x y" "z${nl}w"
run info; [[ $out == "class=my app${tab}x y initialClass=z${nl}w xwayland=false -> gui" ]] || fail "odd info: $out"
win "kit${nl}ty" ''
run copy; expect_calls 'newline inside class is not kitty' "$query"$'\n'"$(chord CTRL c 0xabc)"
win "kitty${nl}${nl}" ''
run copy; expect_calls 'trailing newlines on class dropped' "$query"$'\n'"$(chord 'CTRL SHIFT' c 0xabc)"
win firefox firefox false "0xa b${tab}c\"d"
run copy; expect_calls 'odd address passed through' "$query"$'\n'"$(chord CTRL c "0xa b${tab}c\"d")"
win firefox firefox false $'0xabc\n'
run copy; expect_calls 'trailing newline on address dropped' "$query"$'\n'"$(chord CTRL c 0xabc)"
ok 'spaces, tabs, newlines and quotes behave as before'

# 5. info reports the verdict, queries once, dispatches nothing.
win kitty kitty true;   run info; [[ $out == 'class=kitty initialClass=kitty xwayland=true -> terminal' ]] || fail "info term: $out"
win firefox firefox;    run info; [[ $out == 'class=firefox initialClass=firefox xwayland=false -> gui' ]] || fail "info gui: $out"
expect_calls 'info' "$query"
printf '{"address":"0xabc","class":"x","xwayland":null}' >"$fx/activewindow.json"
run info; [[ $out == 'class=x initialClass=<none> xwayland=false -> gui' ]] || fail "info null xwayland: $out"
printf '{"address":"0xabc","class":"x"}' >"$fx/activewindow.json"
run info; [[ $out == 'class=x initialClass=<none> xwayland=false -> gui' ]] || fail "info missing xwayland: $out"
ok 'info prints the classification and sends nothing'

# 6. The chord goes to the window that was focused at query time.
reset; win kitty kitty true 0xaaa
win firefox firefox false 0xbbb; mv "$fx/activewindow.json" "$fx/next.json"
win kitty kitty true 0xaaa
run copy
expect_calls 'focus change' "$query"$'\n'"$(chord 'CTRL SHIFT' c 0xaaa)"
run copy
expect_calls 'next press follows focus' "$query"$'\n'"$(chord CTRL c 0xbbb)"
ok 'a focus change after the query still targets the queried window'

# 7. Malformed or absent activewindow: no chord, exit 0.
reset
for body in '' '{}' 'null' '[]' '[1,2]' '"str"' '5' 'not json' '{"address":' '{"address":""}' \
  '{"address":null,"class":"kitty"}' '{"class":"kitty"}' '{"address":"0x1","class":"ki\u0000tty","initialClass":"kitty"}' \
  '{"address":"0x1","class":"kitty"}{"address":"0x2"}' '{"address":"0x1","class":"kitty","initialClass":"kitty"} trailing garbage' \
  '{"address":"0x1","class":"kitty","initialClass":"kitty"}'$'\n''{"address":'; do
  printf '%s' "$body" >"$fx/activewindow.json"
  for action in copy cut paste info; do
    run "$action"
    [[ $rc == 0 ]] || fail "malformed '$body' $action: rc=$rc"
    expect_calls "malformed '$body' $action" "$query"
    [[ -z $out ]] || fail "malformed '$body' $action printed: $out"
  done
done
ok 'empty, malformed and incomplete activewindow sends nothing and exits 0'

# 8. Failure and recovery.
win kitty kitty
: >"$fx/fail"
run copy; [[ $rc == 0 ]] || fail "socket down: rc=$rc"
expect_calls 'socket down' "$query"
rm -f "$fx/fail"
run copy; expect_calls 'recovers after socket returns' "$query"$'\n'"$(chord 'CTRL SHIFT' c 0xabc)"
: >"$fx/fail-dispatch"
run copy; [[ $rc == 1 ]] || fail "dropped dispatch: rc=$rc (want hyprctl's status, 1)"
expect_calls 'dropped dispatch is tried once' "$query"$'\n'"$(chord 'CTRL SHIFT' c 0xabc)"
rm -f "$fx/fail-dispatch"
run copy; [[ $rc == 0 ]] || fail "recovery after dropped dispatch: rc=$rc"
expect_calls 'recovers after dispatch drop' "$query"$'\n'"$(chord 'CTRL SHIFT' c 0xabc)"
ok 'socket and dispatch failures are safe and the next press recovers'

# 9. Usage errors exit 2 before any query.
for args in '' bogus 'copy extra-is-ignored'; do
  # shellcheck disable=SC2086
  run $args
  case $args in
    'copy extra-is-ignored') [[ $rc == 0 ]] || fail "extra argument: rc=$rc" ;;
    *) [[ $rc == 2 && $err == usage:* && -z $calls ]] || fail "usage '$args': rc=$rc calls=$calls" ;;
  esac
done
ok 'bad actions exit 2 without calling hyprctl'

# 10. Hot path budget: one query, one dispatch, one jq.
win firefox firefox
for action in copy cut paste info; do
  run "$action"
  [[ $jqs == 1 ]] || fail "$action spawned $jqs jq processes, want 1"
done
run copy; [[ $(wc -l <<<"$calls") == 2 ]] || fail "copy made more than two hyprctl calls"
printf '' >"$fx/activewindow.json"; run copy; [[ $jqs == 0 ]] || fail "empty activewindow still spawned jq"
ok 'a press costs one hyprctl query, one dispatch and one jq'

# 11. Every way the script is installed or launched finds lib/ and the terminal list.
reset; win kitty kitty
want="$query"$'\n'"$(chord 'CTRL SHIFT' c 0xabc)"
check_launch() { # label command...
  local label=$1; shift
  : >"$HCTL_LOG"
  PATH=$stubs:$PATH "$@" copy >/dev/null 2>&1 </dev/null || true
  [[ $(<"$HCTL_LOG") == "$want" ]] || fail "launch via $label: $(<"$HCTL_LOG")"
}
check_launch 'absolute path' "$script"
check_launch 'bash absolute path' bash "$script"
(cd "$repo_root" && check_launch 'repo-relative path' hypr/.config/hypr/scripts/universal-clipboard.sh)
(cd "$scripts" && check_launch './name' ./universal-clipboard.sh)
(cd "$scripts" && check_launch 'bash bare name' bash universal-clipboard.sh)
(cd "$scripts" && check_launch 'bash ../scripts/name' bash ../scripts/universal-clipboard.sh)
(cd "$scripts" && PATH=$scripts:$PATH check_launch 'PATH lookup' universal-clipboard.sh)
mkdir -p "$test_root/home/.config"
ln -s "$repo_root/hypr/.config/hypr" "$test_root/home/.config/hypr"
check_launch 'stow-style symlinked directory' "$test_root/home/.config/hypr/scripts/universal-clipboard.sh"
mkdir -p "$test_root/-odd dir/lib"
cp "$script" "$test_root/-odd dir/"
cp "$scripts/lib/terminals.sh" "$test_root/-odd dir/lib/"
(cd "$test_root" && check_launch 'relative dir starting with - and holding a space' bash -- '-odd dir/universal-clipboard.sh')
check_launch 'absolute dir holding a space' "$test_root/-odd dir/universal-clipboard.sh"
ok 'installed, source, PATH, relative and odd-named launches all find lib/terminals.sh'

# 12. jq output that is not exactly four fields never sends a chord, whatever jq version produced it.
reset; win kitty kitty
for fake in 'x' 'x\0' '0x1\0kitty\0' '0x1\0kitty\0kitty\0' '0x1\0kitty\0kitty\0false\0extra\0' '0x1\0ki\0tty\0kitty\0false\0'; do
  JQ_FAKE=$fake run copy
  [[ $rc == 0 ]] || fail "fake jq '$fake': rc=$rc"
  expect_calls "fake jq '$fake'" "$query"
done
JQ_FAKE='0x1\0\0\0false\0' run copy
expect_calls 'four fields with empty classes still follow the GUI rule' "$query"$'\n'"$(chord CTRL c 0x1)"
JQ_FAKE='0x1\0kitty\0\0' JQ_FAKE_RC=5 run copy
expect_calls 'a failing jq that still printed two fields sends nothing' "$query"
# A failing jq sends nothing even when it printed exactly four fields, with or without a final NUL.
for rc_ in 1 5 137; do
  for fake in '0x1\0ki\0tty\0kitty' '0x1\0ki\0tty\0kitty\0' '0x1\0kitty\0kitty\0false\0' '0x1\0\0\0'; do
    for action in copy paste info; do
      JQ_FAKE=$fake JQ_FAKE_RC=$rc_ run "$action"
      [[ $rc == 0 && -z $out ]] || fail "failing jq (rc $rc_) '$fake' $action: rc=$rc out=$out"
      expect_calls "failing jq (rc $rc_) '$fake' $action" "$query"
    done
  done
done
JQ_FAKE='0x1\0kitty\0kitty\0false\0' run copy
expect_calls 'the same four fields from a jq that succeeded are used' "$query"$'\n'"$(chord 'CTRL SHIFT' c 0x1)"
JQ_FAKE='0x1\0ki\0tty\0kitty\0' run copy
expect_calls 'four fields from a successful jq follow the classification rule' "$query"$'\n'"$(chord CTRL c 0x1)"
ok 'a jq that prints too few or too many fields sends nothing'

# 13. A NUL byte anywhere in a value (real jq) adds a field, so nothing is sent; empty last field is kept.
for body in '{"address":"0x\u0000a","class":"x","initialClass":"x"}' '{"address":"0x1","class":"x","initialClass":"ki\u0000tty"}' \
  '{"address":"0x1","class":"kitty\u0000","initialClass":"kitty"}' '{"address":"0x1","class":"\u0000"}' '{"address":"0x1","class":"x","xwayland":"\u0000"}'; do
  printf '%s' "$body" >"$fx/activewindow.json"
  for action in copy paste info; do
    run "$action"; expect_calls "NUL in '$body' $action" "$query"
    [[ $rc == 0 && -z $out ]] || fail "NUL in '$body' $action: rc=$rc out=$out"
  done
done
printf '{"address":"0x1","class":"x","xwayland":""}' >"$fx/activewindow.json"
run info; [[ $out == 'class=x initialClass=<none> xwayland= -> gui' ]] || fail "empty final field: $out"
run copy; expect_calls 'empty final field' "$query"$'\n'"$(chord CTRL c 0x1)"
printf '{"address":"0x1","class":"","initialClass":"","xwayland":""}' >"$fx/activewindow.json"
run copy; expect_calls 'all-empty trailing fields' "$query"$'\n'"$(chord CTRL c 0x1)"
ok 'embedded NUL sends nothing and empty final fields survive'

printf 'ok: universal-clipboard dispatch\n'
