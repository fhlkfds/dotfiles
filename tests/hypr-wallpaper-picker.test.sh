#!/usr/bin/env bash
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
picker="$repo_root/hypr/.local/bin/hypr-wallpaper-picker"
test_root="$(mktemp -d -t hypr-wallpaper-picker-test.XXXXXX)"
trap 'rm -rf -- "$test_root"' EXIT

# shellcheck source=/dev/null
source "$picker"

fail() {
    printf 'FAIL: %s\n' "$1" >&2
    exit 1
}

command -v jq >/dev/null 2>&1 || {
  printf 'skip: jq is not installed\n'
  exit 0
}


assert_eq() {
    [[ "$1" == "$2" ]] || fail "expected [$1], got [$2]"
}

assert_contains() {
    grep -Fq -- "$2" "$1" || fail "$1 does not contain [$2]"
}

assert_missing() {
    [[ ! -e "$1" ]] || fail "$1 should not exist"
}

# The picker also runs as a CLI here; this stub keeps its notices off the desktop.
mkdir "$test_root/stub-bin"
cat > "$test_root/stub-bin/notify-send" <<STUB
#!/usr/bin/env bash
printf '%s\n' "\$*" >> '$test_root/notifications'
STUB
chmod +x "$test_root/stub-bin/notify-send"
PATH="$test_root/stub-bin:$PATH"

default_wallpaper_dir="$test_root/Pictures/Wallpapers"
mkdir -p "$default_wallpaper_dir"
printf fixture > "$default_wallpaper_dir/default.png"
env -u HYPR_WALLPAPER_DIR HOME="$test_root" "$picker" index > "$test_root/default-index.json"
jq -e --arg path "$default_wallpaper_dir/default.png" \
    '.items[] | select(.path == $path)' "$test_root/default-index.json" >/dev/null || \
    fail "default wallpaper directory was not ~/Pictures/Wallpapers"

wallpaper_dir="$test_root/wallpapers"
runtime_dir="$test_root/runtime"
state_file="$test_root/state/current"
# Never the real wallfx or shell: a transition would play on the live desktop.
wallfx_bin="$test_root/bin/wallfx"
quickshell_bin="$test_root/bin/quickshell"
mkdir -p "$wallpaper_dir/one" "$wallpaper_dir/two"
printf x > "$wallpaper_dir/b space.JPG"
printf x > "$wallpaper_dir/a-雪.png"
printf x > "$wallpaper_dir/ignored.jpeg"
printf x > "$wallpaper_dir/one/same.png"
printf x > "$wallpaper_dir/two/same.png"
printf x > "$wallpaper_dir/line
break.jpg"

list_wallpapers > "$test_root/index.json"
assert_eq 5 "$(jq '.items | length' "$test_root/index.json")"
assert_eq 2 "$(jq '[.items[] | select(.name == "same.png")] | length' "$test_root/index.json")"
jq -e '.items[] | select(.name == "line\nbreak.jpg")' "$test_root/index.json" >/dev/null || \
    fail "newline filename was not preserved in JSON"
if jq -e '.items[] | select(.name == "ignored.jpeg")' "$test_root/index.json" >/dev/null; then
    fail "unsupported JPEG was included"
fi

HYPR_WALLPAPER_DIR="$wallpaper_dir" "$picker" index > "$test_root/cli-index.json"
assert_eq 5 "$(jq '.items | length' "$test_root/cli-index.json")"

cat > "$test_root/wallhaven.json" <<'JSON'
{"data":[{"id":"abc123","path":"https://w.wallhaven.cc/full/ab/wallhaven-abc123.png","thumbs":{"large":"https://th.wallhaven.cc/lg/ab/abc123.jpg"},"resolution":"2560x1440"}],"meta":{"current_page":1,"last_page":2}}
JSON
printf preview > "$test_root/preview.jpg"
printf image > "$test_root/download.png"

dns_mode=allowed
getent() {
    if [[ "$dns_mode" == blocked ]]; then
        printf '146.112.61.104  STREAM %s\n' "$2"
    else
        printf '104.21.4.33  STREAM %s\n' "$2"
    fi
}

curl_mode=search
curl() {
    local output="" previous="" argument
    printf '%s\n' "$*" >> "$test_root/curl.log"
    for argument in "$@"; do
        [[ "$previous" == -o ]] && output="$argument"
        previous="$argument"
    done
    case "$curl_mode" in
        fail) return 1 ;;
        corrupt) printf broken > "$output" ;;
        download) cp "$test_root/download.png" "$output" ;;
        fanout)
            if [[ "$*" == *api/v1/search* ]]; then
                cp "$test_root/fanout.json" "$output"
            else
                local id="${output##*/}"
                id="${id%.part}"
                printf '%s\n' "$id" >> "$test_root/thumb-requests"
                mkdir "$test_root/active/$id"
                printf '%s\n' "$(find "$test_root/active" -mindepth 1 | wc -l)" >> "$test_root/active-counts"
                # i07 outlasts the rest, so completion order differs from API order.
                case "$id" in i07) sleep 0.4 ;; *) sleep 0.15 ;; esac
                rmdir "$test_root/active/$id"
                case "$id" in
                    i05) printf 404; return 22 ;;
                    i09) : > "$output"; printf 200 ;;
                    *) cp "$test_root/preview.jpg" "$output"; printf 200 ;;
                esac
            fi
            ;;
        throttle)
            # Like real curl: the first request for an id in $throttle_reply gets
            # that reply. With --retry, curl waits it out itself and reports only
            # the retry's 200.
            if [[ "$*" == *api/v1/search* ]]; then
                cp "$test_root/fanout.json" "$output"
            else
                local id="${output##*/}" reply=""
                id="${id%.part}"
                printf '%s\n' "$id" >> "$test_root/thumb-requests"
                mkdir "$test_root/active/$id"
                printf '%s\n' "$(find "$test_root/active" -mindepth 1 | wc -l)" >> "$test_root/active-counts"
                if [[ "$(grep -cx -- "$id" "$test_root/thumb-requests")" == 1 ]]; then
                    case " $throttle_reply " in *" $id="*) reply="${throttle_reply#*"$id"=}"; reply="${reply%% *}" ;; esac
                fi
                if [[ -n "$reply" && "$*" != *--retry* ]]; then
                    command sleep 0.1
                    rmdir "$test_root/active/$id"
                    printf '%s' "${reply/:/ }"
                    return 22
                fi
                [[ -z "$reply" ]] || command sleep 0.5
                command sleep 0.15
                rmdir "$test_root/active/$id"
                cp "$test_root/preview.jpg" "$output"
                printf 200
            fi
            ;;
        fanout-fail)
            [[ "$*" == *api/v1/search* ]] && cp "$test_root/fanout.json" "$output" || return 22
            ;;
        search)
            [[ "$*" == *api/v1/search* ]] && \
                cp "$test_root/wallhaven.json" "$output" || \
                cp "$test_root/preview.jpg" "$output"
            ;;
    esac
}

dns_mode=blocked
if search_wallhaven "space cats" 1 > /dev/null 2> "$test_root/dns-blocked.err"; then
    fail "Cisco-blocked search reported success"
fi
assert_contains "$test_root/dns-blocked.err" "Allow wallhaven.cc, th.wallhaven.cc, and w.wallhaven.cc"
assert_missing "$test_root/curl.log"
dns_mode=allowed

search_wallhaven "space cats" 1 > "$test_root/results.json"
assert_eq 1 "$(jq '.items | length' "$test_root/results.json")"
assert_eq abc123 "$(jq -r '.items[0].id' "$test_root/results.json")"
preview="$(jq -r '.items[0].wallpaper' "$test_root/results.json")"
[[ -s "$preview" ]] || fail "Wallhaven preview was not cached"
assert_contains "$test_root/curl.log" "q=space cats"
assert_contains "$test_root/curl.log" "page=1"
assert_contains "$test_root/curl.log" "categories=111"
assert_contains "$test_root/curl.log" "purity=100"
assert_contains "$test_root/curl.log" "sorting=relevance"
assert_contains "$test_root/curl.log" "atleast=1920x1080"

search_wallpapers "space" 1 > "$test_root/combined-results.json"
assert_eq 2 "$(jq '.items | length' "$test_root/combined-results.json")"
assert_eq local "$(jq -r '.items[0].kind' "$test_root/combined-results.json")"
assert_eq "b space.JPG" "$(jq -r '.items[0].name' "$test_root/combined-results.json")"
assert_eq wallhaven "$(jq -r '.items[1].kind' "$test_root/combined-results.json")"

search_wallpapers "space" 2 > "$test_root/page-two-results.json"
assert_eq 1 "$(jq '.items | length' "$test_root/page-two-results.json")"
assert_eq wallhaven "$(jq -r '.items[0].kind' "$test_root/page-two-results.json")"

# Counting stand-ins for the scan tests below: jq counts every run, find counts
# only the picker's own folder scan (-L).
scan_log="$test_root/scans"
jq() { printf 'jq\n' >> "$scan_log"; command jq "$@"; }
find() { [[ "${1:-}" != -L ]] || printf 'find\n' >> "$scan_log"; command find "$@"; }
count_scans() {
    local n=0
    [[ ! -f "$scan_log" ]] || n="$(grep -cx -- "$1" "$scan_log" || true)"
    printf '%s\n' "$n"
}
count_empty_notices() {
    local n=0
    [[ ! -f "$test_root/notifications" ]] || \
        n="$(grep -cF 'No JPG or PNG wallpapers found' "$test_root/notifications" || true)"
    printf '%s\n' "$n"
}
reset_scans() { : > "$scan_log"; : > "$test_root/notifications"; }
curl_runs() { wc -l < "$test_root/curl.log"; }

# The index is one jq run. Odd filenames survive (quote, backslash, leading dash,
# newline, uppercase extension, symlinked file and folder); a dangling link and a
# non-image are left out. The sorted names are a set check, because how
# punctuation sorts depends on the locale.
saved_dir="$wallpaper_dir"
wallpaper_dir="$test_root/odd"
mkdir -p "$wallpaper_dir" "$test_root/outside"
printf x > "$wallpaper_dir/B.png"
printf x > "$wallpaper_dir/a.JPG"
printf x > "$wallpaper_dir/c.PNG"
printf x > "$wallpaper_dir/-dash.jpg"
printf x > "$wallpaper_dir/say \"hi\".png"
printf x > "$wallpaper_dir/back\\slash.png"
printf x > "$wallpaper_dir/nl
two.jpg"
printf x > "$wallpaper_dir/notes.txt"
printf x > "$test_root/outside/linked.png"
ln -s "$test_root/outside/linked.png" "$wallpaper_dir/link.png"
ln -s "$test_root/outside" "$wallpaper_dir/linkdir"
ln -s "$test_root/nowhere.png" "$wallpaper_dir/dangling.png"
reset_scans
list_wallpapers > "$test_root/odd-index.json"
assert_eq 1 "$(count_scans jq)"
assert_eq 1 "$(count_scans find)"
assert_eq 0 "$(count_empty_notices)"
assert_eq '-dash.jpg|B.png|a.JPG|back\slash.png|c.PNG|link.png|linked.png|nl
two.jpg|say "hi".png' \
    "$(command jq -r '[.items[].name] | sort | join("|")' "$test_root/odd-index.json")"
assert_eq "$wallpaper_dir/nl
two.jpg" "$(command jq -r '.items[] | select(.name == "nl\ntwo.jpg") | .path' "$test_root/odd-index.json")"
rm -rf "$wallpaper_dir"
mkdir -p "$wallpaper_dir"

# Order is case-insensitive by path, whatever the case of the name.
printf x > "$wallpaper_dir/c.PNG"
printf x > "$wallpaper_dir/B.png"
printf x > "$wallpaper_dir/a.JPG"
reset_scans
list_wallpapers > "$test_root/order-index.json"
assert_eq 'a.JPG|B.png|c.PNG' "$(command jq -r '[.items[].name] | join("|")' "$test_root/order-index.json")"

# An empty folder and a missing folder both say so once, print the empty index,
# and start no jq at all.
for empty_case in "$test_root/empty-dir" "$test_root/no-such-dir"; do
    wallpaper_dir="$empty_case"
    [[ "$empty_case" == *no-such-dir ]] || mkdir -p "$wallpaper_dir"
    printf x > "$test_root/not-a-wallpaper.txt"
    reset_scans
    list_wallpapers > "$test_root/empty-index.json"
    assert_eq 1 "$(count_empty_notices)"
    assert_eq 0 "$(count_scans jq)"
    assert_eq '{"items":[]}' "$(<"$test_root/empty-index.json")"
done
wallpaper_dir="$test_root/empty-dir"
reset_scans
HYPR_WALLPAPER_DIR="$wallpaper_dir" "$picker" index > "$test_root/empty-cli-index.json"
assert_eq '{"items":[]}' "$(<"$test_root/empty-cli-index.json")"
assert_eq 1 "$(count_empty_notices)"

# Search page 1 scans the folder once and notices an empty one; page 2 and
# later never scan, notice nothing and return only the Wallhaven items.
wallpaper_dir="$saved_dir"
reset_scans
search_wallpapers "space" 1 > "$test_root/scan-page-one.json"
assert_eq 1 "$(count_scans find)"
assert_eq 'local|wallhaven' \
    "$(command jq -r '[.items[].kind] | join("|")' "$test_root/scan-page-one.json")"
reset_scans
search_wallpapers "space" 2 > "$test_root/scan-page-two.json"
assert_eq 0 "$(count_scans find)"
assert_eq 0 "$(count_empty_notices)"
assert_eq wallhaven "$(command jq -r '[.items[].kind] | join("|")' "$test_root/scan-page-two.json")"
assert_eq 2 "$(command jq -r '.last_page' "$test_root/scan-page-two.json")"

wallpaper_dir="$test_root/empty-dir"
reset_scans
search_wallpapers "space" 1 > "$test_root/empty-page-one.json"
assert_eq 1 "$(count_scans find)"
assert_eq 1 "$(count_empty_notices)"
assert_eq wallhaven "$(command jq -r '[.items[].kind] | join("|")' "$test_root/empty-page-one.json")"
for later_page in 2 3 10; do
    reset_scans
    search_wallpapers "space" "$later_page" > "$test_root/empty-later-page.json"
    assert_eq 0 "$(count_scans find)"
    assert_eq 0 "$(count_empty_notices)"
    assert_eq wallhaven "$(command jq -r '[.items[].kind] | join("|")' "$test_root/empty-later-page.json")"
done

# A malformed page is refused before any request; only a literal 1 reaches the
# local scan.
before="$(curl_runs)"
for bad_page in "" 0 01 -1 abc 1x 1.5 "1 2" "2;x"; do
    reset_scans
    if search_wallpapers "space" "$bad_page" > /dev/null 2> "$test_root/bad-page.err"; then
        fail "malformed page [$bad_page] reported success"
    fi
    assert_contains "$test_root/bad-page.err" "Invalid Wallhaven query or page"
    assert_eq 0 "$(count_scans find)"
    assert_eq 0 "$(count_empty_notices)"
done
assert_eq "$before" "$(curl_runs)"

# A big local index must not travel through argv (one argument is capped near
# 128 KiB, so a few thousand files used to fail with "Argument list too long").
# Page 1 keeps every local match, in index order, ahead of the Wallhaven items;
# page 2 still skips the scan.
wallpaper_dir="$test_root/big"
mkdir -p "$wallpaper_dir"
padding="$(printf 'p%.0s' {1..40})"
seq 1 2500 | while read -r n; do
    printf 'big-wall-%05d-%s.png\0' "$n" "$padding"
done | (cd "$wallpaper_dir" && xargs -0 touch)
list_wallpapers > "$test_root/big-index.json"
(($(wc -c < "$test_root/big-index.json") > 131072)) || fail "big index fixture is under 128 KiB"
assert_eq 2500 "$(command jq '.items | length' "$test_root/big-index.json")"
reset_scans
search_wallpapers "big-wall" 1 > "$test_root/big-page-one.json"
assert_eq 1 "$(count_scans find)"
assert_eq 2501 "$(command jq '.items | length' "$test_root/big-page-one.json")"
assert_eq "$(command jq -c '[.items[].path]' "$test_root/big-index.json")" \
    "$(command jq -c '[.items[:2500][].path]' "$test_root/big-page-one.json")"
assert_eq wallhaven "$(command jq -r '.items[2500].kind' "$test_root/big-page-one.json")"
reset_scans
search_wallpapers "big-wall" 2 > "$test_root/big-page-two.json"
assert_eq 0 "$(count_scans find)"
assert_eq wallhaven "$(command jq -r '[.items[].kind] | unique | join("|")' "$test_root/big-page-two.json")"
assert_eq 1 "$(command jq '.items | length' "$test_root/big-page-two.json")"
[[ -z "$(command find "$runtime_dir" -maxdepth 1 -name 'search.*')" ]] || \
    fail "a finished search left its output file behind"

wallpaper_dir="$saved_dir"
unset -f jq find


# Previews download concurrently, but the result must not depend on which
# transfer finishes first: API order, one transfer per unique id, bad previews
# (a failed transfer, an empty file) dropped, nothing left behind.
jq -n '{data: ([range(1; 13)] | map(
         ("i" + (if . < 10 then "0" else "" end) + tostring) as $id |
         {id: $id, resolution: "1920x1080",
          path: ("https://w.wallhaven.cc/full/" + $id + ".jpg"),
          thumbs: {large: ("https://th.wallhaven.cc/lg/" + $id + ".jpg")}})),
       meta: {current_page: 1, last_page: 3}}
     | .data += [.data[2]]' > "$test_root/fanout.json"
fanout_ids='i01 i02 i03 i04 i06 i07 i08 i10 i11 i12 i03'

run_fanout() { # <jobs> [mode] -> results in $test_root/fanout-results.json
    rm -rf -- "$test_root/active"
    mkdir "$test_root/active"
    : > "$test_root/thumb-requests"
    : > "$test_root/active-counts"
    curl_mode="${2:-fanout}"
    HYPR_WALLPAPER_PREVIEW_JOBS="$1" search_wallhaven "lake" 1 > "$test_root/fanout-results.json"
    curl_mode=search
}
peak_transfers() { sort -n "$test_root/active-counts" | tail -1; }

run_fanout 6
assert_eq "$fanout_ids" "$(jq -r '[.items[].id] | join(" ")' "$test_root/fanout-results.json")"
assert_eq 6 "$(peak_transfers)"
assert_eq 12 "$(wc -l < "$test_root/thumb-requests")"
assert_eq 1 "$(grep -c '^i03$' "$test_root/thumb-requests")"
assert_eq "i01.jpg i02.jpg i03.jpg i04.jpg i06.jpg i07.jpg i08.jpg i10.jpg i11.jpg i12.jpg" \
    "$(cd "$runtime_dir/previews" && echo *)"
assert_eq previews "$(cd "$runtime_dir" && echo *)"
[[ -z "$(jobs -p)" ]] || fail "preview workers were left running"
cp "$test_root/fanout-results.json" "$test_root/fanout-6.json"

# The limit is a real limit, and one at a time gives the same answer.
run_fanout 1
assert_eq 1 "$(peak_transfers)"
cmp -s "$test_root/fanout-6.json" "$test_root/fanout-results.json" || \
    fail "serial and concurrent searches returned different results"
run_fanout 3
assert_eq 3 "$(peak_transfers)"
run_fanout nonsense
assert_eq 6 "$(peak_transfers)"
# Overrides can lower the limit but never raise it above six.
run_fanout 50
assert_eq 6 "$(peak_transfers)"
assert_eq "$fanout_ids" "$(jq -r '[.items[].id] | join(" ")' "$test_root/fanout-results.json")"

# HTTP 429 is seen on the first attempt: transfers already running finish, the
# throttled one waits out Retry-After and retries, nothing new starts before it
# is done, and the rest go one at a time. Nothing from curl's status reporting
# reaches stdout.
sleep() { printf '%s\n' "$*" >> "$test_root/sleeps"; }
: > "$test_root/sleeps"
throttle_reply="i02=429:7"
run_fanout 6 throttle
assert_eq 7 "$(<"$test_root/sleeps")"
assert_eq 13 "$(wc -l < "$test_root/thumb-requests")"
assert_eq i02 "$(sed -n 7p "$test_root/thumb-requests")"
assert_eq 6 "$(head -n 7 "$test_root/active-counts" | sort -n | tail -1)"
assert_eq "$(printf '1\n%.0s' {1..6})" "$(tail -n 6 "$test_root/active-counts")"
assert_eq "i01 i02 i03 i04 i05 i06 i07 i08 i09 i10 i11 i12 i03" \
    "$(jq -r '[.items[].id] | join(" ")' "$test_root/fanout-results.json")"
jq -e . "$test_root/fanout-results.json" >/dev/null || fail "429 handling polluted stdout"
assert_eq 12 "$(find "$runtime_dir/previews" -type f | wc -l)"

# A transient failure (503) is retried after a backoff and slows nothing down.
: > "$test_root/sleeps"
throttle_reply="i04=503"
run_fanout 6 throttle
assert_eq 1 "$(<"$test_root/sleeps")"
assert_eq 2 "$(grep -cx i04 "$test_root/thumb-requests")"
(($(tail -n 6 "$test_root/active-counts" | sort -n | tail -1) > 1)) || \
    fail "a 503 serialized the remaining previews"
assert_eq "i01 i02 i03 i04 i05 i06 i07 i08 i09 i10 i11 i12 i03" \
    "$(jq -r '[.items[].id] | join(" ")' "$test_root/fanout-results.json")"

# A Retry-After longer than the picker will wait stops new requests: only the
# transfers already running finish, and the throttled one is not retried.
: > "$test_root/sleeps"
throttle_reply="i02=429:60"
run_fanout 6 throttle
assert_eq "" "$(<"$test_root/sleeps")"
assert_eq "i01 i02 i03 i04 i05 i06" "$(sort "$test_root/thumb-requests" | xargs)"
assert_eq "i01 i03 i04 i05 i06 i03" "$(jq -r '[.items[].id] | join(" ")' "$test_root/fanout-results.json")"
assert_eq "i01.jpg i03.jpg i04.jpg i05.jpg i06.jpg" "$(cd "$runtime_dir/previews" && echo *)"
[[ -z "$(find "$runtime_dir/previews" -name '.*' -type f)" ]] || fail "a throttle marker was left in the previews"
unset -f sleep
# A different failure (404) does not slow the rest down.
run_fanout 6
assert_eq 6 "$(peak_transfers)"

# Every preview failing is still "no results", and cleans up after itself.
rm -rf -- "$runtime_dir/previews"
curl_mode=fanout-fail
if search_wallhaven "lake" 1 > /dev/null 2> "$test_root/fanout-fail.err"; then
    fail "a search with no previews reported success"
fi
curl_mode=search
assert_contains "$test_root/fanout-fail.err" "No Wallhaven results found"
[[ -z "$(find "$runtime_dir" -mindepth 1)" ]] || fail "a failed search left files behind"

# An invalid response starts no transfer at all.
jq '.data[0].id = "not valid"' "$test_root/fanout.json" > "$test_root/fanout-invalid.json"
cp "$test_root/wallhaven.json" "$test_root/wallhaven.json.keep"
cp "$test_root/fanout-invalid.json" "$test_root/wallhaven.json"
: > "$test_root/curl.log"
if search_wallhaven "lake" 1 > /dev/null 2> "$test_root/invalid.err"; then
    fail "an invalid response reported success"
fi
assert_contains "$test_root/invalid.err" "invalid response"
if grep -Fq th.wallhaven.cc "$test_root/curl.log"; then
    fail "previews were requested for an invalid response"
fi
cp "$test_root/wallhaven.json.keep" "$test_root/wallhaven.json"

# Cancelling a search stops every transfer and removes the half-built previews.
mkdir "$test_root/cancel-bin"
cat > "$test_root/cancel-bin/curl" <<'STUB'
#!/usr/bin/env bash
previous=""
for argument in "$@"; do
    [[ "$previous" == -o ]] && output="$argument"
    previous="$argument"
done
if [[ "$*" == *api/v1/search* && -z "${CANCEL_TEST_HANG_API:-}" ]]; then
    cp "$CANCEL_TEST_API" "$output"
else
    printf '%s\n' "$$" >> "$CANCEL_TEST_PIDS"
    exec sleep 30
fi
STUB
printf '#!/usr/bin/env bash\nprintf "104.21.4.33  STREAM %%s\\n" "$2"\n' > "$test_root/cancel-bin/getent"
chmod +x "$test_root/cancel-bin/"*
: > "$test_root/cancel-pids"
mkdir -p "$test_root/cancel-runtime/previews" "$test_root/cancel-runtime/previews.unrelated"
printf old > "$test_root/cancel-runtime/previews/old.jpg"
for unrelated in response.unrelated output.unrelated search.unrelated notes.txt; do
    printf keep > "$test_root/cancel-runtime/$unrelated"
done
# cancel_search <transfers>: starts a CLI search, sends TERM once that many
# transfers are in flight, and checks that every one is gone when it exits and
# only the search's own files went with it.
cancel_search() {
    local searcher status=0 worker
    : > "$test_root/cancel-pids"
    CANCEL_TEST_API="$test_root/fanout.json" CANCEL_TEST_PIDS="$test_root/cancel-pids" \
        HYPR_WALLPAPER_DIR="$wallpaper_dir" HYPR_WALLPAPER_RUNTIME_DIR="$test_root/cancel-runtime" \
        PATH="$test_root/cancel-bin:$PATH" "$picker" search lake 1 > /dev/null 2>&1 &
    searcher=$!
    for _ in {1..100}; do
        (($(wc -l < "$test_root/cancel-pids") >= $1)) && break
        command sleep 0.05
    done
    assert_eq "$1" "$(wc -l < "$test_root/cancel-pids")"
    kill -TERM "$searcher"
    wait "$searcher" || status=$?
    assert_eq 143 "$status"
    while read -r worker; do
        ! kill -0 "$worker" 2>/dev/null || fail "transfer $worker outlived the cancelled search"
    done < "$test_root/cancel-pids"
    assert_eq "$1" "$(wc -l < "$test_root/cancel-pids")"
    assert_eq "notes.txt output.unrelated previews previews.unrelated response.unrelated search.unrelated" \
        "$(cd "$test_root/cancel-runtime" && echo *)"
    assert_eq old.jpg "$(cd "$test_root/cancel-runtime/previews" && echo *)"
}
cancel_search 6
# The same holds while the search request itself is in flight.
CANCEL_TEST_HANG_API=1 cancel_search 1


# Cancelling signals only workers that are still running, never ones already
# reaped (whose pids could by now belong to something else).
cat > "$test_root/reap.sh" <<'SCRIPT'
source "$1"
main_pid=$$
kill() {
    local target
    if [[ $BASHPID == "$main_pid" ]]; then
        for target in "$@"; do
            [[ $target =~ ^[0-9]+$ ]] || continue
            if builtin kill -0 "$target" 2>/dev/null; then
                printf 'alive\n' >> "$REAP_LOG"
            else
                printf 'gone %s\n' "$target" >> "$REAP_LOG"
            fi
        done
    fi
    builtin kill "$@"
}
curl() {
    local previous="" argument output
    for argument in "$@"; do
        [[ "$previous" == -o ]] && output="$argument"
        previous="$argument"
    done
    case "$output" in
        */i01.part | */i02.part) command sleep 0.02 ;;
        */i03.part) command sleep 0.15; builtin kill -TERM "$main_pid"; command sleep 5 ;;
        *) command sleep 5 ;;
    esac
    printf 200
}
download_previews "$2" "$3" ids
SCRIPT
# Two cases: TERM while waiting for a free slot (six previews, two at a time),
# and TERM while the final three drain.
for reap_case in 6:2 3:3; do
    jq -n --argjson n "${reap_case%:*}" \
        '{data: [range(1; $n + 1) | {id: ("i0" + tostring), thumbs: {large: "https://th.wallhaven.cc/x.jpg"}}]}' \
        > "$test_root/reap.json"
    mkdir "$test_root/reap-previews"
    : > "$test_root/reap.log"
    status=0
    REAP_LOG="$test_root/reap.log" HYPR_WALLPAPER_PREVIEW_JOBS="${reap_case#*:}" \
        bash "$test_root/reap.sh" "$picker" "$test_root/reap.json" "$test_root/reap-previews" || status=$?
    assert_eq 143 "$status"
    assert_missing "$test_root/reap-previews"
    grep -Fq alive "$test_root/reap.log" || fail "cancelling signalled no running worker ($reap_case)"
    if grep -Fq gone "$test_root/reap.log"; then
        fail "cancelling signalled a worker that was already reaped ($reap_case)"
    fi
done

magick_ok=1
magick() { ((magick_ok == 1)); }

dns_mode=blocked
if download_wallhaven blocked1 https://w.wallhaven.cc/full/bl/wallhaven-blocked1.png \
    > /dev/null 2> "$test_root/download-dns-blocked.err"; then
    fail "Cisco-blocked download reported success"
fi
assert_contains "$test_root/download-dns-blocked.err" "Allow wallhaven.cc, th.wallhaven.cc, and w.wallhaven.cc"
assert_missing "$wallpaper_dir/wallhaven-blocked1.png.part"
dns_mode=allowed

curl_mode=fail
if download_wallhaven abc123 https://w.wallhaven.cc/full/ab/wallhaven-abc123.png; then
    fail "failed download reported success"
fi
assert_missing "$wallpaper_dir/wallhaven-abc123.png.part"

curl_mode=corrupt
magick_ok=0
if download_wallhaven abc123 https://w.wallhaven.cc/full/ab/wallhaven-abc123.png; then
    fail "corrupt download reported success"
fi
assert_missing "$wallpaper_dir/wallhaven-abc123.png.part"
assert_missing "$wallpaper_dir/wallhaven-abc123.png"

curl_mode=download
magick_ok=1
downloaded="$(download_wallhaven abc123 https://w.wallhaven.cc/full/ab/wallhaven-abc123.png)"
assert_eq "$wallpaper_dir/wallhaven-abc123.png" "$downloaded"
[[ -s "$downloaded" ]] || fail "successful download was not installed"
list_wallpapers > "$test_root/index-after-download.json"
jq -e --arg path "$downloaded" '.items[] | select(.path == $path)' \
    "$test_root/index-after-download.json" >/dev/null || \
    fail "downloaded wallpaper was not added to the local index"

pkill() { return 0; }
pgrep() { return 1; }
hyprpaper() { return 0; }
hyprctl() { return 1; }
sleep() { return 0; }
if set_wallpaper "$downloaded"; then
    fail "failed hyprpaper application reported success"
fi
grep -Fq "hyprpaper failed to set the wallpaper" "$test_root/notifications" || \
    fail "application failure was not reported"

hyprctl() { return 0; }
set_wallpaper "$downloaded" || fail "successful mocked application failed"
jq -e --arg path "$(realpath -e -- "$downloaded")" '.path == $path' \
    "$state_file" >/dev/null || fail "successful application was not persisted"
assert_eq "$(realpath -e -- "$downloaded")" "$(current_wallpaper)"
assert_eq "$(realpath -e -- "$downloaded")" \
    "$(HYPR_WALLPAPER_STATE_FILE="$state_file" "$picker" current)"

# A change with a wallpaper on screen goes through the shell's transition, which
# switches hyprpaper itself; anything missing falls back to hyprpaper directly.
mkdir -p "$test_root/bin"
transition_log="$test_root/transition.log"
cat > "$wallfx_bin" <<'STUB'
#!/usr/bin/env bash
printf 'wallfx %s\n' "$*" >> "$WALLFX_TEST_LOG"
[[ "$1" == pick && -z "${WALLFX_TEST_FAIL:-}" ]] && printf '%s\n' contagion '/my maps/spread-3.png' '/my maps/spread-3-smooth.png'
[[ "$1" != pick || -z "${WALLFX_TEST_FAIL:-}" ]]
STUB
cat > "$quickshell_bin" <<'STUB'
#!/usr/bin/env bash
printf 'quickshell %s\n' "$*" >> "$WALLFX_TEST_LOG"
printf '%s\n' "$@" > "$WALLFX_TEST_LOG.args"
printf '%s\n' "${QUICKSHELL_TEST_REPLY-ok}"
STUB
chmod +x "$wallfx_bin" "$quickshell_bin"
export WALLFX_TEST_LOG="$transition_log"
hyprctl() { printf 'hyprctl %s\n' "$*" >> "$transition_log"; }
pgrep() { return 0; }
old_wallpaper="$(realpath -e -- "$downloaded")"
new_wallpaper="$wallpaper_dir/b space.JPG"

set_wallpaper "$new_wallpaper" || fail "transitioned change failed"
wait
assert_contains "$transition_log" "wallfx pick $new_wallpaper"
# One argument per line in the log: a cache path with a space stays one path.
assert_eq "$(printf '%s\n' ipc call wallfx play "$old_wallpaper" "$new_wallpaper" contagion \
    '/my maps/spread-3.png' '/my maps/spread-3-smooth.png')" "$(cat "$transition_log.args")"
assert_contains "$transition_log" "wallfx warm $wallpaper_dir"
if grep -Fq hyprctl "$transition_log"; then
    fail "a transitioned change also set hyprpaper directly"
fi
assert_eq "$new_wallpaper" "$(current_wallpaper)"

: > "$transition_log"
set_wallpaper "$new_wallpaper" || fail "re-applying the current wallpaper failed"
wait
assert_contains "$transition_log" "hyprctl hyprpaper wallpaper ,$new_wallpaper,cover"
if grep -Fq quickshell "$transition_log"; then
    fail "re-applying the wallpaper on screen played a transition"
fi

persist_wallpaper "$old_wallpaper"
: > "$transition_log"
QUICKSHELL_TEST_REPLY="" set_wallpaper "$new_wallpaper" || fail "change without a shell failed"
wait
assert_contains "$transition_log" "quickshell ipc call wallfx play"
assert_contains "$transition_log" "hyprctl hyprpaper wallpaper ,$new_wallpaper,cover"

persist_wallpaper "$old_wallpaper"
: > "$transition_log"
WALLFX_TEST_FAIL=1 set_wallpaper "$new_wallpaper" || fail "change without transition maps failed"
wait
assert_contains "$transition_log" "hyprctl hyprpaper wallpaper ,$new_wallpaper,cover"
if grep -Fq quickshell "$transition_log"; then
    fail "a change without maps still asked the shell to play"
fi

persist_wallpaper "$old_wallpaper"
: > "$transition_log"
pgrep() { return 1; }
hyprpaper() { printf 'hyprpaper started\n' >> "$transition_log"; }
set_wallpaper "$new_wallpaper" || fail "change with hyprpaper stopped failed"
wait
assert_contains "$transition_log" "hyprpaper started"
assert_contains "$transition_log" "hyprctl hyprpaper wallpaper ,$new_wallpaper,cover"
if grep -Fq quickshell "$transition_log"; then
    fail "a change with hyprpaper stopped played a transition nothing would switch"
fi
pgrep() { return 0; }

rm -f -- "$state_file"
: > "$transition_log"
set_wallpaper "$new_wallpaper" || fail "first-ever change failed"
wait
assert_contains "$transition_log" "hyprctl hyprpaper wallpaper ,$new_wallpaper,cover"
if grep -Fq quickshell "$transition_log"; then
    fail "a change with nothing on screen played a transition"
fi

: > "$transition_log"
restore_wallpaper || fail "restore after a transitioned change failed"
assert_contains "$transition_log" "hyprctl hyprpaper wallpaper ,$new_wallpaper,cover"
if grep -Fq -e quickshell -e wallfx "$transition_log"; then
    fail "restoring at login played a transition"
fi
persist_wallpaper "$downloaded"
hyprctl() { return 0; }
pgrep() { return 1; }
hyprpaper() { return 0; }

printf '{broken json\n' > "$state_file"
if current_wallpaper; then
    fail "malformed wallpaper state reported a current image"
fi

printf '{"path":"%s"}\n' "$test_root/missing.jpg" > "$state_file"
if current_wallpaper; then
    fail "stale wallpaper state reported a current image"
fi

rm -f -- "$state_file"
if current_wallpaper; then
    fail "missing wallpaper state reported a current image"
fi

persist_wallpaper "$downloaded" || fail "wallpaper state fixture could not be restored"

applied_log="$test_root/applied"
apply_wallpaper() { printf '%s\n' "$1" >> "$applied_log"; }
restore_wallpaper || fail "saved wallpaper did not restore"
assert_contains "$applied_log" "$(realpath -e -- "$downloaded")"

rm -f -- "$state_file"
hyprpaper_started=0
ensure_hyprpaper_running() { hyprpaper_started=1; }
restore_wallpaper || fail "missing saved wallpaper did not fall back cleanly"
assert_eq 1 "$hyprpaper_started"

# Explicit theme wallpaper selection is another wallpaper setter. It must write
# the same state document so the most recent explicit choice wins at next login.
python3 - "$repo_root/hypr/.config/hypr/theme/generate.py" "$downloaded" \
    "$test_root/theme-state/current" <<'PY'
import importlib.util
import json
import sys
from pathlib import Path

module_path, wallpaper, state = map(Path, sys.argv[1:])
spec = importlib.util.spec_from_file_location("theme_generate_fixture", module_path)
module = importlib.util.module_from_spec(spec)
assert spec.loader is not None
spec.loader.exec_module(module)
module.WALLPAPER_STATE_FILE = state
module.tl.resolve_wallpaper = lambda _name: wallpaper
module.shutil.which = lambda _name: "/fixture"
module._pids_of = lambda _name: [1]
module._run = lambda *_args, **_kwargs: True

class Theme:
    wallpaper = "fixture"

result = module.apply_wallpaper(Theme())
assert result == wallpaper.name, result
assert json.loads(state.read_text()) == {"path": str(wallpaper.resolve())}

# Theme changes preserve the wallpaper unless the caller explicitly opts in.
captured = []
def capture(args):
    captured.append(args)
    return 0

module.cmd_set = capture
assert module.main(["set", "ethereal"]) == 0
assert captured.pop().wallpaper is False
assert module.main(["set", "ethereal", "--wallpaper"]) == 0
assert captured.pop().wallpaper is True
assert module.main(["set", "ethereal", "--no-wallpaper"]) == 0
assert captured.pop().wallpaper is False
assert module.main(["cycle", "next"]) == 0
assert captured.pop().wallpaper is False
assert module.main(["cycle", "next", "--wallpaper"]) == 0
assert captured.pop().wallpaper is True
PY

[[ -d "$runtime_dir" ]] || fail "search runtime directory was not created"
cleanup
assert_missing "$runtime_dir"

printf 'ok: hypr-wallpaper-picker fixtures\n'
