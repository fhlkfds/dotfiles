#!/usr/bin/env bash
set -euo pipefail

repo_root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
fixture=$(mktemp -d -t dropterminal-test.XXXXXX)
trap 'rm -rf -- "$fixture"' EXIT
fail() { printf 'FAIL: %s\n' "$1" >&2; exit 1; }
mkdir "$fixture/bin"
printf '0x1 DP-1\n' > "$fixture/address"

cat > "$fixture/bin/hyprctl" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$DROPTERMINAL_TEST_CALLS"
case $* in
  'activeworkspace -j') printf '{"id":1}\n' ;;
  'monitors -j') printf '[{"focused":true,"x":1000,"y":0,"width":1920,"height":1080,"scale":1,"name":"DP-2"}]\n' ;;
  'clients -j')
    if [[ -e $DROPTERMINAL_TEST_MOVED ]]; then
      printf '[{"address":"0x1","at":[1336,108],"size":[1248,702],"workspace":{"name":"1"}}]\n'
    else
      printf '[{"address":"0x1","at":[100,100],"size":[800,600],"workspace":{"name":"1"}}]\n'
    fi
    ;;
  dispatch*) [[ $* != *'window.move({ x = 1336'* ]] || : > "$DROPTERMINAL_TEST_MOVED" ;;
  *) printf 'unexpected hyprctl call: %s\n' "$*" >&2; exit 1 ;;
esac
SH
chmod +x "$fixture/bin/hyprctl"

DROPTERMINAL_ADDR_FILE="$fixture/address" DROPTERMINAL_TEST_MOVED="$fixture/moved" \
  DROPTERMINAL_TEST_CALLS="$fixture/calls" \
  PATH="$fixture/bin:$PATH" \
  "$repo_root/hypr/.config/hypr/scripts/Dropterminal.sh" kitty > "$fixture/output"
grep -Fq 'hl.dsp.window.move({ x = 1336, y = 108,' "$fixture/calls"
grep -Fq 'hl.dsp.window.move({ x = 1336, y = -42,' "$fixture/calls" || {
  printf 'FAIL: hide animation used geometry from before the monitor move\n' >&2
  exit 1
}
# A press while another toggle is still sliding is dropped, not run alongside.
: > "$fixture/calls"
flock "$fixture/address.lock" sleep 2 &
holder=$!
sleep 0.2
DROPTERMINAL_ADDR_FILE="$fixture/address" DROPTERMINAL_TEST_CALLS="$fixture/calls" \
  PATH="$fixture/bin:$PATH" "$repo_root/hypr/.config/hypr/scripts/Dropterminal.sh" kitty
[[ ! -s "$fixture/calls" ]] || { printf 'FAIL: overlapping toggle was not dropped\n' >&2; exit 1; }
kill "$holder" 2>/dev/null || true
wait "$holder" 2>/dev/null || true

# First launch: the new scratchpad window gets no flat 0.2 s wait once it is
# mapped with a real size. Only that window counts, and the wait stays bounded.
mkdir "$fixture/spawn-bin"
cat > "$fixture/spawn-bin/sleep" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$DROPTERMINAL_TEST_SLEEPS"
SH
cat > "$fixture/spawn-bin/hyprctl" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$DROPTERMINAL_TEST_CALLS"
case $* in
  'activeworkspace -j') printf '{"id":1}\n' ;;
  'monitors -j') printf '[{"focused":true,"x":0,"y":0,"width":1920,"height":1080,"scale":1,"name":"DP-1"}]\n' ;;
  'clients -j')
    other='{"address":"0x9","at":[0,0],"size":[500,500],"mapped":true,"workspace":{"name":"1"}}'
    if [[ ! -e $DROPTERMINAL_TEST_SPAWNED ]]; then
      printf '[%s]\n' "$other"
      exit 0
    fi
    # Calls since the spawn: the n-th shows the new window once n > MAP_AFTER,
    # and not at all until n > APPEAR_AFTER.
    n=$(($(cat "$DROPTERMINAL_TEST_SPAWNED") + 1)); printf '%s\n' "$n" > "$DROPTERMINAL_TEST_SPAWNED"
    list="$other"
    [[ -z ${DT_UNRELATED:-} ]] ||
      list="$list"',{"address":"0x8","size":[500,500],"mapped":true,"workspace":{"name":"2"}}'
    if ((n > ${DT_APPEAR_AFTER:-0})); then
      if ((n > ${DT_MAP_AFTER:-0})); then
        list="$list"',{"address":"0x1","at":[0,0],"size":[1248,702],"mapped":true,"workspace":{"name":"special:scratchpad"}}'
      elif [[ -n ${DT_ZERO_SIZE:-} ]]; then
        list="$list"',{"address":"0x1","at":[0,0],"size":[0,0],"mapped":true,"workspace":{"name":"special:scratchpad"}}'
      else
        list="$list"',{"address":"0x1","at":[0,0],"size":[1248,702],"mapped":false,"workspace":{"name":"special:scratchpad"}}'
      fi
    fi
    [[ -z ${DT_SECOND_NEW:-} ]] ||
      list="$list"',{"address":"0x2","size":[10,10],"mapped":true,"workspace":{"name":"special:scratchpad"}}'
    printf '[%s]\n' "$list"
    ;;
  dispatch*exec_cmd*) printf 0 > "$DROPTERMINAL_TEST_SPAWNED" ;;
  dispatch*) ;;
  *) printf 'unexpected hyprctl call: %s\n' "$*" >&2; exit 1 ;;
esac
SH
chmod +x "$fixture/spawn-bin/sleep" "$fixture/spawn-bin/hyprctl"

# run_spawn <name> [VAR=value ...]: a first launch against the stand-in.
run_spawn() {
  local name="$1"; shift
  rm -f -- "$fixture/spawn-addr" "$fixture/spawn-addr.lock" "$fixture/spawned"
  : > "$fixture/spawn-calls"; : > "$fixture/spawn-sleeps"
  env "$@" DROPTERMINAL_ADDR_FILE="$fixture/spawn-addr" DROPTERMINAL_TEST_CALLS="$fixture/spawn-calls" \
    DROPTERMINAL_TEST_SLEEPS="$fixture/spawn-sleeps" DROPTERMINAL_TEST_SPAWNED="$fixture/spawned" \
    PATH="$fixture/spawn-bin:$PATH" \
    "$repo_root/hypr/.config/hypr/scripts/Dropterminal.sh" kitty > "$fixture/spawn-out" ||
    fail "$name: the first launch failed"
}
# The five slide steps and the spawn's own 0.05 before them; anything else is a wait.
slide=$'0.05\n0.03\n0.03\n0.03\n0.03\n0.03'
assert_sleeps() { [[ "$(cat "$fixture/spawn-sleeps")" == "$2" ]] || fail "$1: slept [$(tr '\n' ' ' < "$fixture/spawn-sleeps")]"; }
assert_launched() {
  [[ "$(cat "$fixture/spawn-addr")" == '0x1 DP-1' ]] || fail "$1: stored [$(cat "$fixture/spawn-addr")]"
  grep -Fq 'address:0x1' "$fixture/spawn-calls" || fail "$1: never moved the new window"
  grep -Fq 'address:0x9' "$fixture/spawn-calls" && fail "$1: moved an existing window"
  grep -Fq 'address:0x8' "$fixture/spawn-calls" && fail "$1: moved an unrelated new window"
  grep -Fq 'hl.dsp.window.pin({ window = "address:0x1" })' "$fixture/spawn-calls" || fail "$1: did not pin"
  grep -Fq 'hl.dsp.focus({ window = "address:0x1" })' "$fixture/spawn-calls" || fail "$1: did not focus"
  grep -Fq 'workspace = "1", follow = false, window = "address:0x1"' "$fixture/spawn-calls" ||
    fail "$1: did not bring the window to the current workspace"
}

# A ready window skips the wait: no 0.2 s, no polling, same slide.
run_spawn ready
assert_launched ready
assert_sleeps ready "$slide"
grep -Fxq 0.2 "$fixture/spawn-sleeps" && fail 'ready: still waited 0.2 s'

# Mapped late: polled only until it is usable, then straight to the slide.
run_spawn late DT_MAP_AFTER=2
assert_launched late
assert_sleeps late $'0.05\n0.05\n'"$slide"
# Never usable (unmapped, or mapped with no size): at most four polls, then it goes on.
for variant in DT_MAP_AFTER=99 'DT_MAP_AFTER=99 DT_ZERO_SIZE=1'; do
  # shellcheck disable=SC2086
  run_spawn "unready ($variant)" $variant
  assert_launched "unready ($variant)"
  assert_sleeps "unready ($variant)" $'0.05\n0.05\n0.05\n0.05\n'"$slide"
done
# A slow terminal: detection keeps polling, then the ready window skips the wait.
run_spawn slow DT_APPEAR_AFTER=2
assert_launched slow
assert_sleeps slow $'0.05\n0.05\n'"$slide"
# Unrelated windows that are ready never stand in for the new one.
run_spawn unrelated DT_UNRELATED=1 DT_MAP_AFTER=2
assert_launched unrelated
assert_sleeps unrelated $'0.05\n0.05\n'"$slide"
# Two new scratchpad windows are ambiguous: nothing is stored or moved.
run_spawn ambiguous DT_SECOND_NEW=1
[[ ! -s "$fixture/spawn-addr" ]] || fail 'ambiguous: stored an address'
grep -Fq 'window.move' "$fixture/spawn-calls" && fail 'ambiguous: moved a window'

printf 'Dropterminal fixture: ok\n'
