#!/usr/bin/env bash
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
picker="$repo_root/hypr/.local/bin/hypr-wallpaper-picker"
test_root="$(mktemp -d -t hypr-wallpaper-picker-test.XXXXXX)"
trap 'chmod -R u+rwx -- "$test_root" 2>/dev/null; rm -rf -- "$test_root"' EXIT

# The machine running this test may have a default wallpaper of its own.
export HYPR_WALLPAPER_HOST=fixture-host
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

# `index --paths` lists the same files in the same order as `index`, as one
# compact JSON array of paths. Names the shell would mangle must survive.
paths_root="$test_root/paths"
make_valid_names() {
    local root=$1
    mkdir -p "$root/Sub Dir" "$root/Ünï" "$root/dir.jpg" "$root/elsewhere"
    for name in 'Zebra.PNG' 'apple.jpg' 'Éclair.jpg' '_under.png' 'a b.jpg' 'a-b.jpg' 'a.b.jpg' \
            'q"uote.jpg' 'back\slash.png' 'tab	here.jpg' $'bell\a.jpg' $'esc\e[0m.png' \
            $'del\x7f.jpg' $'cr\rname.png' $'ff\fname.jpg' '雪 景色.png' '😀.jpg' '-dash.jpg' \
            '.hidden.jpg' 'Sub Dir/in sub.jpg' 'Ünï/ü.png' 'notes.txt' 'photo.jpeg' 'pic.jpg.part'; do
        printf x > "$root/$name"
    done
    for c in $(seq 1 31); do
        printf x > "$root/ctl-$c-$(printf "\\$(printf '%03o' "$c")").jpg"
    done
    printf x > "$root/elsewhere/target.png"
    ln -s elsewhere/target.png "$root/linked-file.png"
    ln -s elsewhere "$root/linked-dir"
    ln -s missing.png "$root/broken.png"
    printf x > "$root/literal-$(printf '\357\277\275').jpg"
}
make_valid_names "$paths_root"
# Names that are not UTF-8 cannot be JSON strings; a real U+FFFD name can.
invalid_names=0
for raw in 'bad\377utf8.jpg' 'over\300\200long.png' 'sur\355\240\200rogate.png' 'big\364\220\200\200.png' 'trunc\342\200.jpg'; do
    printf x > "$paths_root/$(printf "$raw")"
    invalid_names=$((invalid_names + 1))
done

# The picker runs as a program here, so notify-send must be a stand-in on PATH
# and never the real one.
mkdir -p "$test_root/stubbin"
printf '#!/bin/sh\nprintf "%%s\\n" "$*" >> "%s/notifications"\n' "$test_root" > "$test_root/stubbin/notify-send"
chmod +x "$test_root/stubbin/notify-send"
legacy_items() { PATH="$test_root/stubbin:$PATH" HYPR_WALLPAPER_DIR="$1" "$picker" index 2>/dev/null; }
new_paths() { PATH="$test_root/stubbin:$PATH" HYPR_WALLPAPER_DIR="$1" "$picker" index --paths 2>/dev/null; }

# A folder the user cannot read is skipped by both, without failing the listing.
mkdir "$paths_root/locked"
printf x > "$paths_root/locked/hidden.jpg"
chmod 000 "$paths_root/locked"

: > "$test_root/notifications"
legacy_items "$paths_root" > "$test_root/legacy.json"
new_paths "$paths_root" > "$test_root/paths.json"
paths_count="$(jq 'length' "$test_root/paths.json")"
((paths_count >= 55)) || fail "expected the weird-name fixture, got $paths_count paths"
# Strict output: valid UTF-8, one JSON array, nothing else.
python3 -I - "$test_root/paths.json" <<'PY' || fail "index --paths is not strict UTF-8 JSON"
import json, sys
raw = open(sys.argv[1], "rb").read()
assert raw.endswith(b"\n") and raw.count(b"\n") == 1, "not one line"
text = raw.decode("utf-8")  # strict: raises on any invalid byte
paths = json.loads(text)
assert isinstance(paths, list) and all(isinstance(p, str) and p for p in paths)
PY
# Two code paths: sed when every name is UTF-8, python when one is not. With the
# bad names taken away the first must give exactly the list the second gave.
valid_root="$test_root/valid-only"
make_valid_names "$valid_root"
new_paths "$valid_root" | sed "s|$valid_root|ROOT|g" > "$test_root/fast.json"
new_paths "$paths_root" | sed "s|$paths_root|ROOT|g" > "$test_root/slow.json"
cmp -s "$test_root/fast.json" "$test_root/slow.json" || fail "the fast (sed) and fallback (python) lists differ"
# Each kind of invalid UTF-8 alone must trip the fallback: the test of a name
# is whether it can be decoded, so a name past U+10FFFF counts too.
single=0
for raw in 'a\377b.jpg' 'a\300\200b.jpg' 'a\355\240\200b.jpg' 'a\364\220\200\200b.jpg' 'a\365\200\200\200b.jpg' \
    'a\370\210\200\200\200b.jpg' 'a\342\200b.jpg' 'a\200b.jpg'; do
    single=$((single + 1))
    mkdir -p "$test_root/single-$single"
    printf x > "$test_root/single-$single/ok.jpg"
    printf x > "$test_root/single-$single/$(printf "$raw")"
    only="$(new_paths "$test_root/single-$single")"
    assert_eq "[\"$test_root/single-$single/ok.jpg\"]" "$only"
done
# The truth: what find lists, in sort -z -f order, as bytes. A path that is not
# valid UTF-8 is absent; everything else is listed exactly once, with its
# exact characters (a real U+FFFD name is not confused with a bad byte).
{ find -L "$paths_root" -type f \( -iname '*.jpg' -o -iname '*.png' \) -print0 2>/dev/null || :; } | sort -z -f > "$test_root/truth.bin"
python3 -I - "$test_root/truth.bin" "$test_root/paths.json" "$test_root/legacy.json" "$invalid_names" <<'PY' || fail "index --paths differs from find | sort -z -f"
import json, sys
truth = []
bad = 0
for raw in open(sys.argv[1], "rb").read().split(b"\0"):
    if not raw:
        continue
    try:
        truth.append(raw.decode("utf-8"))
    except UnicodeDecodeError:
        bad += 1
paths = json.loads(open(sys.argv[2], "rb").read().decode("utf-8"))
assert bad == int(sys.argv[4]) and len(truth) == len(paths), (bad, len(truth), len(paths))
assert paths == truth, "paths or order differ from find | sort -z -f"
assert sum("\ufffd" in p for p in paths) == 1, "the real U+FFFD name must appear once"
assert len(set(paths)) == len(paths)
# Derived fields: the old index gives the same file, name, slug and wallpaper for every listed path
legacy = {i["path"]: i for i in json.loads(open(sys.argv[3], "rb").read().decode("utf-8"))["items"]}
for p in paths:
    i = legacy[p]
    assert i["name"] == p.rsplit("/", 1)[-1] and i["slug"] == i["wallpaper"] == p and i["kind"] == "local", p
# and nothing else except the mangled spellings of the bad names
extra = [k for k in legacy if k not in set(paths)]
assert len(extra) == bad and all("\ufffd" in k for k in extra), extra
PY
for needle in 'q"uote.jpg' 'back\slash.png' $'del\x7f.jpg' 'dir.jpg'; do
    if [[ "$needle" == dir.jpg ]]; then
        ! jq -e --arg n "$needle" 'any(.[]; endswith("/" + $n))' "$test_root/paths.json" >/dev/null || \
            fail "a folder named dir.jpg was listed"
    else
        jq -e --arg n "$needle" 'any(.[]; endswith("/" + $n))' "$test_root/paths.json" >/dev/null || \
            fail "[$needle] was not listed"
    fi
done
jq -e 'any(.[]; endswith("/linked-dir/target.png")) and any(.[]; endswith("/linked-file.png"))' \
    "$test_root/paths.json" >/dev/null || fail "symlinked files and folders were not followed"
jq -e 'any(.[]; endswith("/broken.png")) | not' "$test_root/paths.json" >/dev/null || \
    fail "a broken symlink was listed"
[[ ! -s "$test_root/notifications" ]] || fail "a non-empty library notified"
assert_eq 1 "$(wc -l < "$test_root/paths.json")"
# The shell's own parser reads it back, with no stray bytes.
if command -v node >/dev/null 2>&1; then
    node -e '
      const fs = require("fs")
      const paths = JSON.parse(fs.readFileSync(process.argv[1], "utf8"))
      const legacy = JSON.parse(fs.readFileSync(process.argv[2], "utf8")).items
      const kept = legacy.map(i => i.path).filter(p => paths.includes(p))
      if (JSON.stringify(paths) !== JSON.stringify(kept)) process.exit(1)
    ' "$test_root/paths.json" "$test_root/legacy.json" || \
        fail "node did not read index --paths the way jq reads index"
else
    printf 'skip: node not installed, index --paths not parsed with JSON.parse\n'
fi
chmod 755 "$paths_root/locked"

# A symlinked library root, as in a synced ~/Pictures/Wallpapers.
ln -s paths "$test_root/Wall-link"
assert_eq "$(new_paths "$paths_root" | jq -c 'map(sub("^'"$paths_root"'"; ""))')" \
    "$(new_paths "$test_root/Wall-link" | jq -c 'map(sub("^'"$test_root"'/Wall-link"; ""))')"

# Empty and missing folders: an empty list and a notification, exit 0, like index.
mkdir "$test_root/empty-lib"
for dir in "$test_root/empty-lib" "$test_root/no-such-dir"; do
    : > "$test_root/notifications"
    out="$(new_paths "$dir")" || fail "index --paths failed on $dir"
    assert_eq '[]' "$out"
    assert_contains "$test_root/notifications" "No JPG or PNG wallpapers found"
    assert_eq '[]' "$(legacy_items "$dir" | jq -c '.items')"
done

# A big library of non-ASCII names. `index` pipes through `jq -Rs`, which reads
# its input in chunks and can split a multi-byte character at a chunk edge, so
# a name comes out with U+FFFD in it. `index --paths` must keep every name whole.
big_root="$test_root/big-utf8"
mkdir -p "$big_root"
python3 -I - "$big_root" <<'PY'
import sys
for i in range(3000):
    open(f"{sys.argv[1]}/雪景色-{i:04d}-山川-{'ü' * (i % 7)}.jpg", "w").close()
PY
big_paths="$(new_paths "$big_root")"
assert_eq 3000 "$(jq 'length' <<< "$big_paths")"
assert_eq 0 "$(jq '[.[] | select(contains("\ufffd"))] | length' <<< "$big_paths")"
assert_eq "$(find "$big_root" -type f | LC_ALL=C sort | md5sum)" \
    "$(jq -r '.[]' <<< "$big_paths" | LC_ALL=C sort | md5sum)"

# Arguments: --paths is the only option, and the plain index is unchanged.
for bad in "index --path" "index --paths extra" "index extra"; do
    # shellcheck disable=SC2086
    if "$picker" $bad >/dev/null 2>&1; then fail "[$bad] should be a usage error"; fi
    # shellcheck disable=SC2086
    "$picker" $bad >/dev/null 2>&1 || assert_eq 2 "$?"
done

# A failing stage is an error with nothing published, never a silent or partial
# list; the next run recovers. Each stand-in prints half a row, then fails.
mkdir -p "$test_root/failbin"
fail_stage() { # name, text printed before failing
    # the stand-in reads its input first, as the real tool would, so a failure
    # cannot be mistaken for the stage before it being killed by SIGPIPE
    printf '#!/bin/sh\ncat >/dev/null\nprintf "%%s" %s\nexit 1\n' "$2" > "$test_root/failbin/$1"
    chmod +x "$test_root/failbin/$1"
}
good_valid="$(new_paths "$valid_root")"
for stage in sort sed tr python3; do
    for root in "$valid_root" "$paths_root"; do
        # python3 only runs when the UTF-8 check of the text fails, so make iconv fail
        for partial in '' "'[\"/half'" "'/half\\0'"; do
            fail_stage "$stage" "$partial"
            if [[ "$stage" == python3 ]]; then printf '#!/bin/sh\nexit 1\n' > "$test_root/failbin/iconv"; chmod +x "$test_root/failbin/iconv"; fi
            if out="$(PATH="$test_root/failbin:$test_root/stubbin:$PATH" HYPR_WALLPAPER_DIR="$root" "$picker" index --paths 2>/dev/null)"; then
                fail "index --paths succeeded with a failing $stage ($root)"
            fi
            assert_eq '' "$out"
        done
        rm -f "$test_root/failbin/$stage" "$test_root/failbin/iconv"
    done
done
# grep is the filter. Exit 1 is "kept nothing" (an empty list); a real error (2),
# a missing grep (127), or half a row before any exit is a failure, nothing published.
for code in 2 127; do
    printf '#!/bin/sh\ncat >/dev/null\nexit %s\n' "$code" > "$test_root/failbin/grep"
    chmod +x "$test_root/failbin/grep"
    for root in "$valid_root" "$paths_root"; do
        if out="$(PATH="$test_root/failbin:$test_root/stubbin:$PATH" HYPR_WALLPAPER_DIR="$root" "$picker" index --paths 2>/dev/null)"; then
            fail "index --paths succeeded with grep exiting $code ($root)"
        fi
        assert_eq '' "$out"
    done
done
printf '#!/bin/sh\ncat >/dev/null\nprintf "%%s" "[half"\nexit 1\n' > "$test_root/failbin/grep"
chmod +x "$test_root/failbin/grep"
if out="$(PATH="$test_root/failbin:$test_root/stubbin:$PATH" HYPR_WALLPAPER_DIR="$valid_root" "$picker" index --paths 2>/dev/null)"; then
    fail "index --paths published half a row from a grep that exited 1"
fi
assert_eq '' "$out"
# A locale that is not installed makes grep keep everything (as in the C locale).
# The text then fails the UTF-8 check and python gives the same list as before.
printf '#!/bin/sh\nLC_ALL=C exec "%s" "$@"\n' "$(command -v grep)" > "$test_root/failbin/grep"
chmod +x "$test_root/failbin/grep"
assert_eq "$(new_paths "$paths_root")" "$(PATH="$test_root/failbin:$test_root/stubbin:$PATH" HYPR_WALLPAPER_DIR="$paths_root" "$picker" index --paths 2>/dev/null)"
assert_eq "$good_valid" "$(PATH="$test_root/failbin:$test_root/stubbin:$PATH" HYPR_WALLPAPER_DIR="$valid_root" "$picker" index --paths 2>/dev/null)"
rm -f "$test_root/failbin/grep"
# With the locale present, grep alone drops the names that are not UTF-8: python
# is not needed, and a library with such names still answers when it is broken.
printf '#!/bin/sh\nexit 127\n' > "$test_root/failbin/python3"
chmod +x "$test_root/failbin/python3"
assert_eq "$(new_paths "$paths_root")" "$(PATH="$test_root/failbin:$test_root/stubbin:$PATH" HYPR_WALLPAPER_DIR="$paths_root" "$picker" index --paths 2>/dev/null)"
rm -f "$test_root/failbin/python3"
# A folder holding only names that are not UTF-8: grep keeps nothing (exit 1),
# an empty list and the notification, exit 0, like an empty folder.
mkdir -p "$test_root/all-invalid"
for raw in 'a\377.jpg' 'b\300\200.png' 'c\364\220\200\200.jpg'; do printf x > "$test_root/all-invalid/$(printf "$raw")"; done
: > "$test_root/notifications"
assert_eq '[]' "$(new_paths "$test_root/all-invalid")"
assert_contains "$test_root/notifications" "No JPG or PNG wallpapers found"
# iconv missing or failing is not a failure: the text is checked by python instead.
printf '#!/bin/sh\nexit 127\n' > "$test_root/failbin/iconv"
chmod +x "$test_root/failbin/iconv"
assert_eq "$good_valid" "$(PATH="$test_root/failbin:$test_root/stubbin:$PATH" HYPR_WALLPAPER_DIR="$valid_root" "$picker" index --paths 2>/dev/null)"
rm -f "$test_root/failbin/iconv"
assert_eq "$good_valid" "$(new_paths "$valid_root")"
assert_eq "$((paths_count + 1 + invalid_names))" "$(legacy_items "$paths_root" | jq '.items | length')"
assert_eq "$((paths_count + 1))" "$(new_paths "$paths_root" | jq 'length')"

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
    exec cp "$CANCEL_TEST_API" "$output"
elif [[ ${CANCEL_PHASE:-} == output ]]; then
    printf image > "$output"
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


# Interrupt the picker at the very next command after a launch, or as it
# assembles the final page. Do not depend on sleep timing to hit these gaps.
cat > "$test_root/interrupt.sh" <<'SCRIPT'
source "$1"
phase=$2
set -T
interrupt() {
    [[ $BASHPID == "$$" ]] || return 0
    case "$phase:$BASH_COMMAND" in
        api:wait\ *|worker:active=\$\(\(*)
            echo "$!" > "$CANCEL_TEST_PIDS" ;;
        output:jq\ --arg\ query*) ;;
        *) return 0 ;;
    esac
    kill -TERM "$$"
}
trap interrupt DEBUG
search_wallpapers lake 2
SCRIPT
for phase in api worker output; do
    status=0
    : > "$test_root/gap-pid"
    CANCEL_PHASE="$phase" \
        CANCEL_TEST_API="$test_root/fanout.json" CANCEL_TEST_PIDS="$test_root/gap-pid" \
        HYPR_WALLPAPER_DIR="$wallpaper_dir" HYPR_WALLPAPER_RUNTIME_DIR="$test_root/gap-runtime" \
        PATH="$test_root/cancel-bin:$PATH" bash "$test_root/interrupt.sh" "$picker" "$phase" \
        > "$test_root/gap-out" || status=$?
    assert_eq 143 "$status"
    [[ ! -s "$test_root/gap-out" ]] || fail "cancel during $phase returned results"
    [[ $phase == output || -s "$test_root/gap-pid" ]] || fail "missing child pid during $phase"
    while read -r pid; do
        ! kill -0 "$pid" 2>/dev/null || fail "cancel during $phase left child $pid"
    done < "$test_root/gap-pid"
    [[ -z "$(find "$test_root/gap-runtime" -name 'search.*')" ]] || fail "cancel during $phase left scratch files"
done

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
work=$3
trap 'cancel_wallhaven "$work"' TERM INT HUP
download_previews "$2" "$work" ids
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

# A machine with a default wallpaper starts with it when none is saved.
host_default="$wallpaper_dir/frieren-meteor-shower.png"
printf x > "$host_default"
host_default="$(realpath -e -- "$host_default")"
mkdir "$test_root/host-bin"
cat > "$test_root/host-bin/hyprctl" <<STUB
#!/usr/bin/env bash
printf '%s\n' "\$*" >> '$test_root/host-calls'
exit "\${HOST_HYPRCTL_STATUS:-0}"
STUB
printf '#!/bin/sh\nexit 0\n' > "$test_root/host-bin/pgrep"
printf '#!/bin/sh\nexit 0\n' > "$test_root/host-bin/sleep"
chmod +x "$test_root/host-bin/"*
: > "$test_root/host-calls"
host_restore() {
    local host=$1
    shift
    PATH="$test_root/host-bin:$PATH" HYPR_WALLPAPER_HOST="$host" \
        HYPR_WALLPAPER_DIR="$wallpaper_dir" HYPR_WALLPAPER_STATE_FILE="$state_file" \
        "$picker" restore "$@"
}

assert_eq "" "$(host_restore fixture-host --dry-run)"
host_restore fixture-host || fail "restore on a host without a default failed"
assert_eq "" "$(cat "$test_root/host-calls")"
assert_missing "$state_file"

for host in Kelper tycho tycho.example.net; do
    assert_eq "$host_default" "$(host_restore "$host" --dry-run)"
done
assert_eq "" "$(cat "$test_root/host-calls")"
assert_missing "$state_file"
status=0
host_restore Kelper --bogus 2>/dev/null || status=$?
assert_eq 2 "$status"

# A default that could not be shown is not saved.
if HOST_HYPRCTL_STATUS=1 host_restore Kelper 2>/dev/null; then
    fail "failed default wallpaper application reported success"
fi
assert_missing "$state_file"

: > "$test_root/host-calls"
printf '{"path":"%s"}\n' "$test_root/missing.jpg" > "$state_file"
host_restore Kelper || fail "default wallpaper did not restore"
assert_eq "hyprpaper wallpaper ,$host_default,cover" "$(cat "$test_root/host-calls")"
assert_eq "$host_default" "$(current_wallpaper)"

# A wallpaper the user picked wins over the default.
persist_wallpaper "$downloaded"
picked="$(realpath -e -- "$downloaded")"
assert_eq "$picked" "$(host_restore Kelper --dry-run)"
: > "$test_root/host-calls"
host_restore Kelper || fail "picked wallpaper did not restore over the default"
assert_eq "hyprpaper wallpaper ,$picked,cover" "$(cat "$test_root/host-calls")"

# A deleted default falls back to an empty desktop.
rm -f -- "$state_file" "$host_default"
: > "$test_root/host-calls"
assert_eq "" "$(host_restore Kelper --dry-run)"
host_restore Kelper || fail "deleted default wallpaper did not fall back cleanly"
assert_eq "" "$(cat "$test_root/host-calls")"
assert_missing "$state_file"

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
