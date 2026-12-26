#!/usr/bin/env bash
# Selective clipboard wipe: one batched delete, pins and arrivals untouched,
# failures reported and recoverable. Part 1 uses stub tools to count calls and
# check their order. Part 2 runs a private, real cliphist database.
set -euo pipefail

repo_root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
wipe="$repo_root/hypr/.config/hypr/scripts/clipboard-wipe.sh"
helper="$repo_root/hypr/.config/hypr/scripts/clipboard-pins.py"
test_root=$(mktemp -d -t clipboard-wipe-test.XXXXXX)
trap 'rm -rf -- "$test_root"' EXIT

fail() {
  printf 'FAIL: %s\n' "$1" >&2
  exit 1
}

# ---- Part 1: stub tools -------------------------------------------------
stubs="$test_root/stubs"
mkdir -p "$stubs" "$test_root/home/.config/hypr/scripts"
ln -s "$wipe" "$test_root/home/.config/hypr/scripts/clipboard-wipe.sh"
ln -s "$helper" "$test_root/home/.config/hypr/scripts/clipboard-pins.py"
cat >"$stubs/wl-copy" <<'SH'
#!/usr/bin/env bash
printf 'wl-copy %s\n' "$*" >>"$STUB_LOG"
exit "${STUB_CLEAR_STATUS:-0}"
SH
cat >"$stubs/cliphist" <<'SH'
#!/usr/bin/env bash
printf 'cliphist %s\n' "$*" >>"$STUB_LOG"
case $1 in
  list)
    [[ ${STUB_LIST_STATUS:-0} == 0 ]] || exit "$STUB_LIST_STATUS"
    cat "$STUB_LIST"
    # An entry copied while the wipe runs appears after the snapshot.
    [[ -z ${STUB_ARRIVAL:-} ]] || printf '%b\n' "$STUB_ARRIVAL" >>"$STUB_LIST"
    ;;
  decode) printf 'content-%s' "$2" ;;
  delete)
    while IFS= read -r row; do printf 'stdin %s\n' "$row" >>"$STUB_LOG"; done
    exit "${STUB_DELETE_STATUS:-0}"
    ;;
esac
SH
chmod +x "$stubs"/*

stub_run() { # args for the wipe; sets $status and $test_root/log
  : >"$test_root/log"
  status=0
  HOME="$test_root/home" PATH="$stubs:$PATH" STUB_LOG="$test_root/log" \
    STUB_LIST="$test_root/list" "$wipe" "$@" >"$test_root/out" 2>"$test_root/err" || status=$?
}
log_has() { grep -Fxq -- "$1" "$test_root/log"; }
log_lines() { grep -c -- "$1" "$test_root/log" || true; }
delete_stdin() { sed -n 's/^stdin //p' "$test_root/log"; }

printf '9\tnine\n8\teight\n7\tseven pinned\n6\tsix\ttab inside\n5\tfive\n' >"$test_root/list"
stub_run 7
((status == 0)) || fail "selective wipe failed: $(<"$test_root/err")"
[[ $(log_lines '^cliphist delete') == 1 ]] || fail 'selective wipe did not use exactly one delete'
[[ $(delete_stdin | paste -sd,) == 9,8,6,5 ]] ||
  fail "delete did not get the unpinned IDs in list order: $(delete_stdin | paste -sd,)"
[[ $(sed -n 1p "$test_root/log") == 'wl-copy --clear' ]] || fail 'clipboard was not cleared before history'
[[ $(sed -n 2p "$test_root/log") == 'cliphist list' ]] || fail 'history was read before the clipboard was cleared'
log_has 'cliphist wipe' && fail 'selective wipe ran a full wipe'

# Rows without a numeric ID, blank rows and a pinned ID with no row are skipped.
printf 'garbage\tx\n\n12x\tbad id\n 13\tspace\n9\tnine\n7\tpinned\n' >"$test_root/list"
stub_run 7 99 abc ''
((status == 0)) || fail 'malformed rows or pin IDs failed the wipe'
[[ $(delete_stdin | paste -sd,) == 9 ]] || fail "malformed rows reached delete: $(delete_stdin | paste -sd,)"

# Only pinned rows left: nothing to delete, no delete call.
printf '7\tseven\n6\tsix\n' >"$test_root/list"
stub_run 7 6
((status == 0)) || fail 'all-pinned wipe failed'
[[ $(log_lines '^cliphist delete') == 0 ]] || fail 'all-pinned wipe still called delete'

# Empty history, and pins that match nothing.
: >"$test_root/list"
stub_run 7
((status == 0)) || fail 'empty history failed the wipe'
[[ $(log_lines '^cliphist delete') == 0 ]] || fail 'empty history called delete'
printf '3\tthree\n2\ttwo\n' >"$test_root/list"
stub_run 7
[[ $(delete_stdin | paste -sd,) == 3,2 ]] || fail 'missing pinned ID changed what was deleted'

# No pins: one full wipe, no listing.
stub_run
((status == 0)) || fail 'a full wipe failed'
log_has 'cliphist wipe' || fail 'no pins did not use a full wipe'
[[ $(log_lines '^cliphist list') == 0 ]] || fail 'a full wipe listed history'
stub_run --pins '[]'
log_has 'cliphist wipe' || fail 'empty pin list did not use a full wipe'

# A long preview never reaches delete: only IDs do.
printf '4\t%s\n3\tpin\n' "$(head -c 300000 /dev/zero | tr '\0' 'p')" >"$test_root/list"
stub_run 3
[[ $(delete_stdin) == 4 ]] || fail 'a long preview reached delete'

# Rows copied after the snapshot are never deleted.
printf '3\tthree\n2\ttwo\n' >"$test_root/list"
STUB_ARRIVAL='4\tarrived' stub_run 99
[[ $(delete_stdin | paste -sd,) == 3,2 ]] || fail 'a row copied after the snapshot was deleted'

# Failures: clear first, then leave history alone; report list and delete errors.
printf '3\tthree\n2\ttwo\n' >"$test_root/list"
STUB_CLEAR_STATUS=1 stub_run 3
((status != 0)) || fail 'a failed clear was ignored'
! grep -q '^cliphist' "$test_root/log" || fail 'a failed clear touched history'
STUB_LIST_STATUS=1 stub_run 3
((status != 0)) || fail 'a failed list was ignored'
[[ $(log_lines '^cliphist delete') == 0 ]] || fail 'a failed list still deleted'
STUB_DELETE_STATUS=3 stub_run 3
((status == 3)) || fail "a failed delete exited $status, not 3"

# --pins resolves hashes, then deletes everything else in one call.
printf '3\tthree\n2\ttwo\n1\tone\n' >"$test_root/list"
hash=$(printf content-2 | sha256sum | cut -d' ' -f1)
stub_run --pins "[{\"id\":\"2\",\"hash\":\"$hash\"}]"
[[ $(log_lines '^cliphist delete') == 1 ]] || fail '--pins used more than one delete'
[[ $(delete_stdin | paste -sd,) == 3,1 ]] || fail '--pins did not follow the resolved IDs'
stub_run --pins 'not json'
((status != 0)) || fail 'bad pins were accepted'
[[ $(log_lines '^cliphist delete') == 0 ]] || fail 'bad pins reached delete'
! log_has 'wl-copy --clear' || fail 'bad pins cleared the clipboard'

# ---- Part 2: real cliphist ---------------------------------------------
if ! command -v cliphist >/dev/null 2>&1; then
  printf 'skip: cliphist is not installed, real database wipe check not run\n'
  printf 'ok: clipboard wipe stub fixtures\n'
  exit 0
fi
real_cliphist=$(command -v cliphist)
real="$test_root/real"
mkdir -p "$real/cache" "$real/config/cliphist" "$real/bin" "$real/home/.config/hypr/scripts"
printf 'max-items 500\n' >"$real/config/cliphist/config"
ln -s "$wipe" "$real/home/.config/hypr/scripts/clipboard-wipe.sh"
ln -s "$helper" "$real/home/.config/hypr/scripts/clipboard-pins.py"
printf '#!/bin/sh\nexit 0\n' >"$real/bin/wl-copy"
chmod +x "$real/bin/wl-copy"

ch() { HOME="$real/home" XDG_CACHE_HOME="$real/cache" XDG_CONFIG_HOME="$real/config" \
  PATH="$real/bin:$PATH" "$@"; }
rows() { ch "$real_cliphist" list | cut -f1; }
decode_hash() { ch "$real_cliphist" decode "$1" | sha256sum | cut -d' ' -f1; }
reset_db() { rm -rf "$real/cache"; mkdir -p "$real/cache"; }
store() { printf '%s' "$1" | ch "$real_cliphist" store; }

# Many entries with one pin: the pin keeps its ID and bytes; the rest is gone.
reset_db
pad=$(head -c 120 /dev/zero | tr '\0' 'x')
for i in $(seq 1 60); do store "$pad-$i"; done
store "$(printf '\001\002\377')binary"
newest=$(rows | sed -n 1p)
pin=$(rows | tail -n1)
pin_hash=$(decode_hash "$pin")
before_mid=$(rows | sed -n 30p)
ch "$wipe" "$pin" || fail 'real selective wipe failed'
[[ $(rows | paste -sd,) == "$pin" ]] || fail "survivors are not just the pin: $(rows | paste -sd,)"
[[ $(decode_hash "$pin") == "$pin_hash" ]] || fail 'pinned content changed'
[[ -n $newest && -n $before_mid ]] || fail 'fixture rows were not created'

# Two pins, one of them the newest row: both survive in their original order.
reset_db
for i in $(seq 1 20); do store "$pad-$i"; done
first=$(rows | sed -n 1p); last=$(rows | tail -n1)
ch "$wipe" "$first" "$last" || fail 'two-pin wipe failed'
[[ $(rows | paste -sd,) == "$first,$last" ]] || fail 'two pins did not survive in order'

# A signed pin resolves through the hash and follows a renumbered entry.
reset_db
store "$pad-a"; store "$pad-b"
old=$(rows | tail -n1)
digest=$(decode_hash "$old")
preview=$(ch "$real_cliphist" list | tail -n1 | cut -f2-)
pins=$(printf '[{"id":"%s","preview":"%s","hash":"%s"}]' "$old" "$preview" "$digest")
ch "$wipe" --pins "$pins" || fail 'real --pins wipe failed'
[[ $(rows | paste -sd,) == "$old" ]] || fail '--pins wipe changed the pin ID'

# Every row pinned, and a pinned ID that is not there: nothing else changes.
all=$(rows | paste -sd' ')
# shellcheck disable=SC2086
ch "$wipe" $all 424242 || fail 'all-pinned wipe failed'
[[ $(rows | paste -sd' ') == "$all" ]] || fail 'all-pinned wipe changed history'

# A failed clear leaves every row in place.
printf '#!/bin/sh\nexit 1\n' >"$real/bin/wl-copy"
before=$(ch "$real_cliphist" list)
ch "$wipe" "$old" && fail 'wipe ignored a failed clear'
[[ $(ch "$real_cliphist" list) == "$before" ]] || fail 'a failed clear deleted history'
printf '#!/bin/sh\nexit 0\n' >"$real/bin/wl-copy"

# An entry copied between the snapshot and the delete survives.
reset_db
for i in $(seq 1 30); do store "$pad-$i"; done
pin=$(rows | tail -n1)
cat >"$real/bin/cliphist" <<SH
#!/usr/bin/env bash
case \$1 in
  list)
    "$real_cliphist" list
    [[ ! -e "$real/arrive" ]] || { printf 'late arrival' | "$real_cliphist" store; rm -f "$real/arrive"; }
    ;;
  delete)
    if [[ -e "$real/fail-once" ]]; then rm -f "$real/fail-once"; cat >/dev/null; exit 4; fi
    exec "$real_cliphist" delete
    ;;
  *) exec "$real_cliphist" "\$@" ;;
esac
SH
chmod +x "$real/bin/cliphist"
touch "$real/arrive"
ch "$wipe" "$pin" || fail 'wipe with a late arrival failed'
latest=$(rows | sed -n 1p)
[[ $(rows | paste -sd,) == "$latest,$pin" ]] || fail 'the late arrival or the pin did not survive alone'
[[ $(ch "$real_cliphist" decode "$latest") == 'late arrival' ]] || fail 'the late arrival changed'

# A failed delete changes nothing, and running the wipe again finishes the job.
reset_db
for i in $(seq 1 30); do store "$pad-$i"; done
pin=$(rows | tail -n1)
before=$(rows | paste -sd,)
touch "$real/fail-once"
status=0
ch "$wipe" "$pin" || status=$?
((status == 4)) || fail "a failed real delete exited $status, not 4"
[[ $(rows | paste -sd,) == "$before" ]] || fail 'a failed delete removed or renumbered rows'
ch "$wipe" "$pin" || fail 'the wipe did not recover after a failed delete'
[[ $(rows | paste -sd,) == "$pin" ]] || fail 'recovery left unpinned rows or lost the pin'
rm -f "$real/bin/cliphist"

# Why one delete is safe: cliphist rejects a blank or garbled ID line before
# it deletes anything, and an ID that no longer exists is ignored.
reset_db
for i in 1 2 3; do store "$pad-$i"; done
two=$(rows | sed -n 2p)
ids=$(rows | paste -sd' ')
if printf '%s\n\n%s\n' "$(rows | sed -n 1p)" "$two" | ch "$real_cliphist" delete 2>/dev/null; then
  fail 'cliphist accepted a blank ID line'
fi
[[ $(rows | paste -sd' ') == "$ids" ]] || fail 'cliphist deleted part of a rejected batch'
printf '%s\n99999\n' "$two" | ch "$real_cliphist" delete || fail 'cliphist rejected a missing ID'
[[ $(rows | grep -cx "$two" || true) == 0 ]] || fail 'a missing ID stopped the rest of the batch'

# A preview beyond cliphist's 64 KiB line limit must still delete (cliphist
# 0.6+ configures the width; older builds cap previews and skip this check).
help_text=$(ch "$real_cliphist" -h 2>&1 || true)
if grep -q preview-width <<<"$help_text"; then
  reset_db
  printf 'max-items 500\npreview-width 200000\n' >"$real/config/cliphist/config"
  head -c 150000 /dev/zero | tr '\0' 'a' | ch "$real_cliphist" store
  head -c 150000 /dev/zero | tr '\0' 'b' | ch "$real_cliphist" store
  pin=$(rows | tail -n1)
  ch "$wipe" "$pin" || fail 'wipe failed with long previews'
  [[ $(rows | paste -sd,) == "$pin" ]] || fail 'a long preview kept an unpinned row'
fi

printf 'ok: clipboard wipe stub and real cliphist fixtures\n'
