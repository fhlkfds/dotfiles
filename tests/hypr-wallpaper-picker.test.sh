#!/usr/bin/env bash
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
picker="$repo_root/hypr/.local/bin/hypr-wallpaper-picker"
test_root="$(mktemp -d -t hypr-wallpaper-picker-test.XXXXXX)"
trap 'chmod -R u+rwx -- "$test_root" 2>/dev/null; rm -rf -- "$test_root"' EXIT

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
big_root="$test_root/big"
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
