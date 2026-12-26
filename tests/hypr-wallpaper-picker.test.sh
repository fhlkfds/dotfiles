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

default_wallpaper_dir="$test_root/Pictures/Wallpapers"
mkdir -p "$default_wallpaper_dir"
printf fixture > "$default_wallpaper_dir/default.png"
env -u HYPR_WALLPAPER_DIR HOME="$test_root" "$picker" index > "$test_root/default-index.json"
jq -e --arg path "$default_wallpaper_dir/default.png" \
    '.items[] | select(.path == $path)' "$test_root/default-index.json" >/dev/null || \
    fail "default wallpaper directory was not ~/Pictures/Wallpapers"

notify-send() {
    printf '%s\n' "$*" >> "$test_root/notifications"
}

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
    if [[ "$curl_mode" == previews ]]; then
        previews_curl "$@"
        return
    fi
    printf '%s\n' "$*" >> "$test_root/curl.log"
    for argument in "$@"; do
        [[ "$previous" == -o ]] && output="$argument"
        previous="$argument"
    done
    case "$curl_mode" in
        fail) return 1 ;;
        corrupt) printf broken > "$output" ;;
        download) cp "$test_root/download.png" "$output" ;;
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

# --- Wallhaven previews: bounded parallel fetch ---------------------------
# The fixture curl records how many previews are in flight at once, and can be
# told to delay, fail, or empty out any one preview.
conc_dir="$test_root/inflight"
declare -A preview_delay=()
preview_fail=""
preview_empty=""
previews_json="$test_root/previews.json"

make_previews_json() {
    printf '%s\n' "$@" | jq -Rn '{
      data: [inputs | {
        id: ., resolution: "1920x1080",
        path: ("https://w.wallhaven.cc/full/" + . + ".png"),
        thumbs: {large: ("https://th.wallhaven.cc/lg/" + . + ".jpg")}
      }],
      meta: {current_page: 1, last_page: 1}
    }' > "$previews_json"
}

preview_stub() {
    local output="$1" id="${1##*/}"
    id="${id%.jpg}"
    mkdir -p "$conc_dir"
    mkdir "$conc_dir/$BASHPID"
    find "$conc_dir" -mindepth 1 | wc -l >> "$test_root/peaks"
    command sleep "${preview_delay[$id]:-0}"
    rmdir "$conc_dir/$BASHPID"
    printf '%s\n' "$id" >> "$test_root/finished"
    case " $preview_fail " in *" $id "*) return 22 ;; esac
    case " $preview_empty " in *" $id "*) : > "$output"; return 0 ;; esac
    printf preview > "$output"
}

previews_curl() {
    local output="" previous="" argument
    printf '%s\n' "$*" >> "$test_root/curl.log"
    for argument in "$@"; do
        [[ "$previous" == -o ]] && output="$argument"
        previous="$argument"
    done
    if [[ "$*" == *api/v1/search* ]]; then
        cp "$previews_json" "$output"
    else
        preview_stub "$output"
    fi
}

peak_in_flight() {
    sort -n "$test_root/peaks" | tail -1
}

assert_no_search_temp() {
    local leftover
    for leftover in "$runtime_dir"/search.* "$runtime_dir"/response.* "$runtime_dir"/output.* \
        "$runtime_dir"/previews.* "$runtime_dir"/wallhaven.*; do
        [[ ! -e "$leftover" ]] || fail "search left $leftover behind"
    done
}

run_previews() { # run a search with a fresh peak counter; prints nothing on failure
    rm -rf "$conc_dir" "$test_root/peaks"
    : > "$test_root/peaks"
    : > "$test_root/finished"
    : > "$test_root/curl.log"
    search_wallhaven "sky" 1 > "$test_root/preview-results.json" 2> "$test_root/preview-results.err"
}

curl_mode=previews
rm -rf "$runtime_dir"

# The concurrency cap: only 1 to 8 is honoured; anything else, including
# strings that overflow Bash arithmetic, falls back to the default.
assert_eq 4 "$(env -u HYPR_WALLPAPER_PREVIEW_JOBS bash -c 'source "$1"; preview_job_limit' _ "$picker")"
huge=18446744073709551616
for pair in 1:1 3:3 8:8 9:4 10:4 99:4 0:4 -2:4 abc:4 "":4 2.5:4 " 3":4 "03":4 \
    "$huge:4" "18446744073709551617:4" "9223372036854775808:4" "0$huge:4"; do
    assert_eq "${pair#*:}" \
        "$(HYPR_WALLPAPER_PREVIEW_JOBS="${pair%%:*}" bash -c 'source "$1"; preview_job_limit' _ "$picker")"
done

# Result order survives a reversed completion order, and the cap holds.
ids=(p0 p1 p2 p3 p4 p5 p6 p7 p8 p9 p10 p11)
make_previews_json "${ids[@]}"
preview_delay=([p0]=0.4 [p1]=0.3 [p2]=0.2 [p3]=0.1)
export HYPR_WALLPAPER_PREVIEW_JOBS=4
run_previews || fail "parallel preview search failed"
assert_eq "${ids[*]}" "$(jq -r '[.items[].id] | join(" ")' "$test_root/preview-results.json")"
for id in "${ids[@]}"; do
    [[ -s "$runtime_dir/previews/$id.jpg" ]] || fail "preview $id was not cached"
done
assert_eq 4 "$(peak_in_flight)"
assert_eq 12 "$(grep -c -- 'th.wallhaven.cc' "$test_root/curl.log")"
assert_no_search_temp

# Every preview request keeps the HTTPS-only rules.
grep -v api/v1/search "$test_root/curl.log" > "$test_root/preview-calls.log"
assert_eq 12 "$(wc -l < "$test_root/preview-calls.log")"
while IFS= read -r line; do
    [[ "$line" == *"--proto =https"* && "$line" == *"--proto-redir =https"* && \
        "$line" == *"https://th.wallhaven.cc/lg/"* ]] || fail "preview request was not HTTPS-only: $line"
done < "$test_root/preview-calls.log"

# A cap of one is the old serial behaviour.
preview_delay=()
HYPR_WALLPAPER_PREVIEW_JOBS=1 run_previews || fail "serial preview search failed"
assert_eq 1 "$(peak_in_flight)"
assert_eq "${ids[*]}" "$(jq -r '[.items[].id] | join(" ")' "$test_root/preview-results.json")"

# An oversized or overflowing cap falls back to the default, so a typo cannot
# start every curl at once or stall the search before it starts one.
many=()
for ((n = 0; n < 20; n++)); do many+=("m$n"); done
make_previews_json "${many[@]}"
for id in "${many[@]}"; do preview_delay[$id]=0.2; done
HYPR_WALLPAPER_PREVIEW_JOBS=18446744073709551616 run_previews || fail "overflowing cap search failed"
assert_eq 4 "$(peak_in_flight)"
HYPR_WALLPAPER_PREVIEW_JOBS=99 run_previews || fail "oversized cap search failed"
assert_eq 4 "$(peak_in_flight)"
assert_eq 20 "$(jq '.items | length' "$test_root/preview-results.json")"
preview_delay=()
make_previews_json "${ids[@]}"

# A failed and an empty preview are dropped; the rest keep their order.
preview_fail="p3"
preview_empty="p5"
run_previews || fail "search with dropped previews failed"
assert_eq "p0 p1 p2 p4 p6 p7 p8 p9 p10 p11" \
    "$(jq -r '[.items[].id] | join(" ")' "$test_root/preview-results.json")"
assert_missing "$runtime_dir/previews/p3.jpg"
assert_missing "$runtime_dir/previews/p5.jpg"
[[ -s "$runtime_dir/previews/p4.jpg" ]] || fail "surviving preview p4 was removed"
assert_no_search_temp

# Every preview fails: the search fails, the last good previews stay, nothing is left behind.
preview_fail="${ids[*]}"
preview_empty=""
if run_previews; then
    fail "search with no previews reported success"
fi
assert_contains "$test_root/preview-results.err" "No Wallhaven results found"
[[ -s "$runtime_dir/previews/p4.jpg" ]] || fail "failed search removed the last good previews"
assert_no_search_temp

# Recovery: the next search works and replaces the old previews.
preview_fail=""
make_previews_json q0 q1 q2
run_previews || fail "search after a failed one did not recover"
assert_eq "q0 q1 q2" "$(jq -r '[.items[].id] | join(" ")' "$test_root/preview-results.json")"
assert_missing "$runtime_dir/previews/p4.jpg"
[[ -s "$runtime_dir/previews/q1.jpg" ]] || fail "recovered search did not cache q1"
assert_no_search_temp

# A repeated id is fetched once, and both entries are kept.
make_previews_json q0 q1 q0 q2
run_previews || fail "search with a repeated id failed"
assert_eq 3 "$(grep -c -- 'th.wallhaven.cc' "$test_root/curl.log")"
assert_eq "q0 q1 q0 q2" "$(jq -r '[.items[].id] | join(" ")' "$test_root/preview-results.json")"

# A non-HTTPS thumbnail rejects the whole response before any preview is fetched.
make_previews_json q0 q1
jq '.data[1].thumbs.large = "http://th.wallhaven.cc/lg/q1.jpg"' "$previews_json" > "$previews_json.new"
mv -- "$previews_json.new" "$previews_json"
if run_previews; then
    fail "plain-HTTP thumbnail was accepted"
fi
assert_contains "$test_root/preview-results.err" "invalid response"
assert_eq 0 "$(grep -c -- 'th.wallhaven.cc' "$test_root/curl.log")"
assert_no_search_temp

# A slow straggler does not hold the other slots: every later preview starts
# and finishes while it is still running, so it finishes last.
make_previews_json "${ids[@]}"
preview_delay=([p0]=0.8)
HYPR_WALLPAPER_PREVIEW_JOBS=3 run_previews || fail "straggler search failed"
assert_eq p0 "$(tail -1 "$test_root/finished")"
assert_eq 12 "$(wc -l < "$test_root/finished")"
assert_eq "${ids[*]}" "$(jq -r '[.items[].id] | join(" ")' "$test_root/preview-results.json")"
preview_delay=()
unset HYPR_WALLPAPER_PREVIEW_JOBS

# Cancelling a search (WallpaperState signals the process when the user leaves
# Wallhaven) at any point: during the API request, during the previews, with
# TERM or HUP. Every curl dies, no temp path is left, nothing reaches stdout.
# Then a fresh search must work as if nothing happened.
cancel_bin="$test_root/cancel-bin"
cancel_runtime="$test_root/cancel-runtime"
mkdir -p "$cancel_bin"
make_previews_json "${ids[@]}"
cp "$previews_json" "$test_root/cancel.json"
cat > "$cancel_bin/curl" <<STUB
#!/bin/bash
out=""
for ((i = 1; i <= \$#; i++)); do
    [[ "\${!i}" == -o ]] && { j=\$((i + 1)); out="\${!j}"; }
done
if [[ "\$*" == *api/v1/search* ]]; then
    if [[ "\${CANCEL_PHASE:-}" != api ]]; then cp "$test_root/cancel.json" "\$out"; exit 0; fi
else
    [[ "\${CANCEL_PHASE:-}" != none ]] || { printf image > "\$out"; exit 0; }
fi
: > "$test_root/cancel-pids/\$\$"
exec sleep 30
STUB
printf '#!/bin/bash\nexit 1\n' > "$cancel_bin/getent"
printf '#!/bin/bash\nexit 0\n' > "$cancel_bin/notify-send"
chmod +x "$cancel_bin"/*

cancel_picker() { # SIGNAL PHASE EXPECTED_CURLS
    local sig="$1" phase="$2" want="$3" status=0 pidfile leftover
    rm -rf "$test_root/cancel-pids"
    mkdir -p "$test_root/cancel-pids" "$cancel_runtime"
    # A previous good search's previews must survive someone else's cancel.
    mkdir -p "$cancel_runtime/previews"
    printf old > "$cancel_runtime/previews/keep.jpg"
    CANCEL_PHASE="$phase" PATH="$cancel_bin:$PATH" HYPR_WALLPAPER_DIR="$wallpaper_dir" \
        HYPR_WALLPAPER_RUNTIME_DIR="$cancel_runtime" HYPR_WALLPAPER_PREVIEW_JOBS=4 \
        "$picker" search sky 1 > "$test_root/cancel.out" 2> /dev/null &
    picker_pid=$!
    for _ in {1..100}; do
        (($(find "$test_root/cancel-pids" -type f | wc -l) >= want)) && break
        command sleep 0.05
    done
    assert_eq "$want" "$(find "$test_root/cancel-pids" -type f | wc -l)"
    kill "-$sig" "$picker_pid"
    wait "$picker_pid" || status=$?
    case "$sig" in TERM) assert_eq 143 "$status" ;; HUP) assert_eq 129 "$status" ;; esac
    assert_eq 0 "$(wc -c < "$test_root/cancel.out")"
    for pidfile in "$test_root/cancel-pids"/*; do
        ! kill -0 "${pidfile##*/}" 2>/dev/null || fail "$sig during $phase left curl ${pidfile##*/} running"
    done
    for leftover in "$cancel_runtime"/search.* "$cancel_runtime"/response.* "$cancel_runtime"/output.* \
        "$cancel_runtime"/previews.* "$cancel_runtime"/wallhaven.*; do
        [[ ! -e "$leftover" ]] || fail "$sig during $phase left $leftover behind"
    done
    [[ -s "$cancel_runtime/previews/keep.jpg" ]] || fail "$sig during $phase removed the earlier previews"
}

for sig in TERM HUP; do
    cancel_picker "$sig" api 1
    cancel_picker "$sig" previews 4
done

# The signal lands in the gap between starting a curl and recording its pid:
# the hook sends TERM from inside track_search_pid, before the pid is stored.
# The handler must still stop that curl (it finds it in the job table).
gap_dir="$test_root/gap"
gap_pids="$test_root/gap-pids"
assert_gap_cancelled() { # LABEL STATUS CURLS_STARTED
    local pid
    assert_eq 143 "$2"
    [[ -s "$gap_pids" ]] || fail "$1: no curl was started"
    while read -r pid; do
        ! kill -0 "$pid" 2>/dev/null || fail "$1: curl $pid survived the cancel"
    done < "$gap_pids"
    # Every curl was a 30 s sleeper, so "dead" means the cancel killed it.
    assert_eq "$3" "$(wc -l < "$gap_pids")"
    assert_missing "$gap_dir"
}

for phase in api previews; do
    rm -rf "$gap_dir" "$gap_pids" "$test_root/cancel-pids"
    mkdir -p "$gap_dir" "$test_root/cancel-pids"
    gap_status=0
    gap_expected=1
    [[ "$phase" == api ]] || gap_expected=3
    (
        source "$picker"
        # The file's curl function would shadow the slow stub on PATH.
        unset -f curl
        export CANCEL_PHASE="$phase" PATH="$cancel_bin:$PATH"
        gap_starts=0
        # Signal on the first API curl, or the third preview curl (two are already recorded).
        gap_at=1
        [[ "$phase" == api ]] || gap_at=3
        track_search_pid() {
            printf '%s\n' "$1" >> "$gap_pids"
            gap_starts=$((gap_starts + 1))
            ((gap_starts != gap_at)) || kill -TERM "$BASHPID"
            search_pids[$1]="$2"
        }
        search_temp_paths=("$gap_dir")
        begin_search_cancel
        if [[ "$phase" == api ]]; then
            tracked_curl -o "$gap_dir/response" https://wallhaven.cc/api/v1/search
        else
            download_previews "$gap_dir" "p0"$'\t'"https://x/p0" "p1"$'\t'"https://x/p1" \
                "p2"$'\t'"https://x/p2" "p3"$'\t'"https://x/p3"
        fi
        exit 0
    ) > /dev/null 2>&1 || gap_status=$?
    assert_gap_cancelled "gap during $phase" "$gap_status" "$gap_expected"
done

# Recovery: the next search after a cancel returns full, fresh results.
CANCEL_PHASE=none PATH="$cancel_bin:$PATH" HYPR_WALLPAPER_DIR="$wallpaper_dir" \
    HYPR_WALLPAPER_RUNTIME_DIR="$cancel_runtime" "$picker" search sky 1 \
    > "$test_root/recovered.json" 2> /dev/null || fail "search after a cancel failed"
assert_eq "${ids[*]}" "$(jq -r '[.items[] | select(.kind == "wallhaven") | .id] | join(" ")' "$test_root/recovered.json")"
[[ -s "$cancel_runtime/previews/p0.jpg" ]] || fail "recovered search did not cache previews"
assert_missing "$cancel_runtime/previews/keep.jpg"
for leftover in "$cancel_runtime"/search.*; do
    [[ ! -e "$leftover" ]] || fail "recovered search left $leftover behind"
done

curl_mode=search
rm -rf "$runtime_dir"
search_wallhaven "space cats" 1 > /dev/null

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
