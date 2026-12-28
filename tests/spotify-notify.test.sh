#!/usr/bin/env bash
set -euo pipefail

repo_root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
script="$repo_root/hypr/.config/hypr/scripts/spotify-notify.sh"
test_root=$(mktemp -d -t spotify-notify-test.XXXXXX)
trap 'rm -rf -- "$test_root"' EXIT

fail() {
  printf 'FAIL: %s\n' "$1" >&2
  exit 1
}

real_find=$(command -v find)
real_sha1sum=$(command -v sha1sum)
bin="$test_root/bin"
mkdir -p "$bin"

# Plays $TEST_ROOT/tracks: a line is a track, "SLEEP n" waits.
cat >"$bin/playerctl" <<'STUB'
#!/usr/bin/env bash
while IFS= read -r line; do
  case "$line" in
    'SLEEP '*) sleep "${line#SLEEP }" ;;
    *) printf '%s\n' "$line" ;;
  esac
done <"$TEST_ROOT/tracks"
STUB
# Writes the URL as the "image" and counts downloads. URLs ending in /fail
# leave a partial file and exit like a failed transfer.
cat >"$bin/curl" <<'STUB'
#!/usr/bin/env bash
out=""; url=""
while [ $# -gt 0 ]; do
  case "$1" in
    -o) out="$2"; shift 2 ;;
    http*) url="$1"; shift ;;
    *) shift ;;
  esac
done
printf '%s\n' "$url" >>"$TEST_ROOT/curl.log"
printf '%s' "$url" >"$out"
case "$url" in */fail) exit 22 ;; esac
STUB
# One line per notification: its arguments, shell-quoted, then whether the
# probe file was still in the cache at that moment. With TEST_AGE_AFTER_FIRST
# set, the probe file is backdated past seven days right after the first
# notification is logged, which is after the watcher's first sweep, so the
# watcher cannot race it.
cat >"$bin/notify-send" <<'STUB'
#!/usr/bin/env bash
printf '%q ' "$@" >>"$TEST_ROOT/notify.log"
if [ -e "$XDG_CACHE_HOME/spotify-art/early.jpg" ]; then
  printf '[early kept]\n' >>"$TEST_ROOT/notify.log"
else
  printf '[early gone]\n' >>"$TEST_ROOT/notify.log"
fi
if [ -n "${TEST_AGE_AFTER_FIRST:-}" ] && [ "$(wc -l <"$TEST_ROOT/notify.log")" -eq 1 ]; then
  touch -d '9 days ago' "$XDG_CACHE_HOME/spotify-art/early.jpg"
fi
STUB
# Counts directory scans, then does the real work.
cat >"$bin/find" <<STUB
#!/usr/bin/env bash
printf '%s\n' "\$*" >>"\$TEST_ROOT/find.log"
exec "$real_find" "\$@"
STUB
# The checksum suffix is stripped in the shell, so cut must never run.
cat >"$bin/cut" <<'STUB'
#!/usr/bin/env bash
printf 'cut %s\n' "$*" >>"$TEST_ROOT/cut.log"
exit 1
STUB
chmod +x "$bin"/*

case_n=0
# new_case: fresh cache and logs. Sets case_dir and cache. Write the tracks
# after it, so a heredoc that mentions case_dir sees this case's directory.
new_case() {
  case_n=$((case_n + 1))
  case_dir="$test_root/case$case_n"
  cache="$case_dir/cache/spotify-art"
  mkdir -p "$cache"
  : >"$case_dir/curl.log"
  : >"$case_dir/find.log"
  : >"$case_dir/notify.log"
  : >"$case_dir/cut.log"
}
run_case() {
  TEST_ROOT="$case_dir" XDG_CACHE_HOME="$case_dir/cache" PATH="$bin:$PATH" \
    bash "$script"
}
art_path() {
  local sum _
  read -r sum _ < <(printf '%s' "$1" | "$real_sha1sum")
  printf '%s/%s.jpg' "$cache" "$sum"
}
count() { wc -l <"$case_dir/$1"; }
notify_line() { sed -n "${1}p" "$case_dir/notify.log"; }

# --- Case 1: repeated tracks reuse art and sweep the cache only once --------
new_case
cat >"$case_dir/tracks" <<'TRACKS'
Daughtry|Over You|Daughtry|https://art.example/a
Bad Omens|Limits|Limits|https://art.example/b
Daughtry|Over You|Daughtry|https://art.example/a
TRACKS
: >"$cache/stale.jpg"
touch -d '8 days ago' "$cache/stale.jpg"
: >"$cache/recent.jpg"
touch -d '6 days ago' "$cache/recent.jpg"
run_case

art_a=$(art_path https://art.example/a)
art_b=$(art_path https://art.example/b)
[ "$art_a" != "$art_b" ] || fail 'different tracks share one art file'
[ "$(cat "$art_a")" = https://art.example/a ] || fail 'first card has the wrong art'
[ "$(cat "$art_b")" = https://art.example/b ] || fail 'second card has the wrong art'
[ "$(count curl.log)" -eq 2 ] || fail 'cached art was downloaded again'
[ "$(count notify.log)" -eq 3 ] || fail "expected 3 notifications, got $(count notify.log)"
[ "$(count find.log)" -eq 1 ] || fail "expected 1 cache sweep for 3 tracks, got $(count find.log)"
[ "$(cat "$case_dir/find.log")" = "$cache -maxdepth 1 -type f -mtime +7 -delete" ] ||
  fail 'cache sweep changed its seven-day policy'
[ ! -e "$cache/stale.jpg" ] || fail 'the first sweep kept art older than seven days'
[ -e "$cache/recent.jpg" ] || fail 'the sweep removed art newer than seven days'
[ ! -s "$case_dir/cut.log" ] || fail 'the art checksum still spawns cut'
[ "$(notify_line 1)" = "$(printf '%q ' -a Spotify -r 991049 -i "$art_a" 'Now Playing' $'Over You\nDaughtry — Daughtry')[early gone]" ] ||
  fail "first notification changed: $(notify_line 1)"
[ "$(notify_line 3)" = "$(notify_line 1)" ] || fail 'a repeated track did not repeat its notification'

# --- Case 2: art past seven days that plays again is reused and kept --------
new_case
cat >"$case_dir/tracks" <<'TRACKS'
Daughtry|Over You|Daughtry|https://art.example/a
Bad Omens|Limits|Limits|https://art.example/b
TRACKS
art_a=$(art_path https://art.example/a)
printf cached-a >"$art_a"
touch -d '10 days ago' "$art_a"
run_case
[ "$(cat "$art_a")" = cached-a ] || fail 'expired art that played again was replaced or swept'
[ "$(count curl.log)" -eq 1 ] || fail 'expired art that played again was downloaded again'
[ "$(cat "$case_dir/curl.log")" = https://art.example/b ] || fail 'wrong art was downloaded'
[ -n "$("$real_find" "$art_a" -mmin -2)" ] || fail 'a cache hit did not refresh the art age'
[ "$(count find.log)" -eq 1 ] || fail 'expected 1 sweep'

# --- Case 3: sweeps wait out the interval, then run again -------------------
new_case
cat >"$case_dir/tracks" <<'TRACKS'
Daughtry|Over You|Daughtry|https://art.example/a
Bad Omens|Limits|Limits|https://art.example/b
SLEEP 2.3
Daughtry|Over You|Daughtry|https://art.example/a
TRACKS
: >"$cache/early.jpg"
SPOTIFY_NOTIFY_CLEANUP_INTERVAL=2 TEST_AGE_AFTER_FIRST=1 run_case
[ "$(count notify.log)" -eq 3 ] || fail 'interval case lost a notification'
# Aged right after the first notification: still there for the second track (no sweep
# within the interval), gone for the third (interval elapsed).
case "$(notify_line 1)" in *'[early kept]') ;; *) fail 'early art was missing before it aged' ;; esac
case "$(notify_line 2)" in *'[early kept]') ;; *) fail 'swept again inside the interval' ;; esac
case "$(notify_line 3)" in *'[early gone]') ;; *) fail 'no sweep after the interval elapsed' ;; esac
[ "$(count find.log)" -eq 2 ] || fail "expected 2 sweeps across the interval, got $(count find.log)"

# --- Case 4: local file art never touches the network or the cache sweep ----
new_case
cat >"$case_dir/tracks" <<TRACKS
Local Natives|Wide Eyes|Gorilla Manor|file://$case_dir/cover art.jpg
Local Natives|Sun Hands|Gorilla Manor|file://$case_dir/missing.jpg
Solo Act|Single||file://$case_dir/cover art.jpg
Nobody||Nothing|file://$case_dir/cover art.jpg
TRACKS
printf cover >"$case_dir/cover art.jpg"
run_case
[ "$(count notify.log)" -eq 3 ] || fail "expected 3 notifications, got $(count notify.log) (a track without a title is skipped)"
[ "$(notify_line 1)" = "$(printf '%q ' -a Spotify -r 991049 -i "$case_dir/cover art.jpg" 'Now Playing' $'Wide Eyes\nLocal Natives — Gorilla Manor')[early gone]" ] ||
  fail "file URL art was not passed through: $(notify_line 1)"
[ "$(notify_line 2)" = "$(printf '%q ' -a Spotify -r 991049 'Now Playing' $'Sun Hands\nLocal Natives — Gorilla Manor')[early gone]" ] ||
  fail "a missing art file still got an icon: $(notify_line 2)"
[ "$(notify_line 3)" = "$(printf '%q ' -a Spotify -r 991049 -i "$case_dir/cover art.jpg" 'Now Playing' $'Single\nSolo Act')[early gone]" ] ||
  fail "a track without an album changed its body: $(notify_line 3)"
[ ! -s "$case_dir/curl.log" ] || fail 'file URL art was downloaded'
[ ! -s "$case_dir/find.log" ] || fail 'file URL art swept the cache'

# --- Case 5: a failed download shows the card without art, then retries -----
new_case
cat >"$case_dir/tracks" <<'TRACKS'
Bad Omens|Limits|Limits|https://art.example/fail
Daughtry|Over You|Daughtry|https://art.example/a
Bad Omens|Limits|Limits|https://art.example/fail
TRACKS
run_case
art_fail=$(art_path https://art.example/fail)
[ "$(count notify.log)" -eq 3 ] || fail 'a failed download dropped a notification'
[ "$(notify_line 1)" = "$(printf '%q ' -a Spotify -r 991049 'Now Playing' $'Limits\nBad Omens — Limits')[early gone]" ] ||
  fail "failed download did not fall back to a card without art: $(notify_line 1)"
[ "$(notify_line 3)" = "$(notify_line 1)" ] || fail 'the retry after a failure changed the card'
[ ! -e "$art_fail" ] && [ ! -e "$art_fail.part" ] || fail 'a failed download left a file in the cache'
[ "$(grep -c '/fail$' "$case_dir/curl.log")" -eq 2 ] || fail 'a failed download was not retried on the next play'
case "$(notify_line 2)" in *'-i '*) ;; *) fail 'a good download after a failure lost its art' ;; esac
[ "$(count find.log)" -eq 1 ] || fail "failed downloads still sweep the cache every track, got $(count find.log) sweeps"

printf 'ok: spotify-notify\n'
