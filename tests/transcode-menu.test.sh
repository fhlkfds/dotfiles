#!/usr/bin/env bash
# Fixture test for transcode-menu.sh: the exact rows Rofi receives, their
# order, which file each row selects, and every way out of the menu. Uses
# stand-in rofi, file, notify-send and transcode programs, so it needs no
# ImageMagick or ffmpeg. The speed side lives in transcode-menu.bench.sh.
set -euo pipefail

repo_root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
menu="${TRANSCODE_MENU_UNDER_TEST:-$repo_root/hypr/.config/hypr/scripts/transcode-menu.sh}"
test_root=$(mktemp -d -t transcode-menu-test.XXXXXX)
trap 'rm -rf -- "$test_root"' EXIT

fail() {
  printf 'FAIL: %s\n' "$1" >&2
  exit 1
}

assert_eq() {
  [[ "$1" == "$2" ]] || fail "$3: expected [$1], got [$2]"
}

mkdir -p "$test_root/bin" "$test_root/runtime"
theme="$test_root/theme.rasi"
: > "$theme"

# Rofi stand-in. Stage 1 (the media list) saves what it was given and answers
# with row ROFI_PICK, or with the literal ROFI_REPLY. Stages 2 and 3 answer
# with the first item. ROFI_CANCEL_AT=N makes stage N exit 1, like Escape.
cat > "$test_root/bin/rofi" <<'SH'
#!/usr/bin/env bash
stage=$(( $(cat "$ROFI_STATE" 2>/dev/null || echo 0) + 1 ))
printf '%s' "$stage" > "$ROFI_STATE"
printf '%s\0' "stage$stage" "$@" >> "$ROFI_ARGS"
[[ -z "${ROFI_NO_READ:-}" ]] || exit 1
input=$(cat; printf x)
input=${input%x}
if [[ "$stage" == 1 ]]; then printf '%s' "$input" > "$ROFI_STDIN"; fi
[[ "$stage" == "${ROFI_CANCEL_AT:-0}" ]] && exit 1
case "$stage" in
  1)
    if [[ -n "${ROFI_REPLY+x}" ]]; then printf '%s\n' "$ROFI_REPLY"
    else printf '%s' "$input" | sed -n "${ROFI_PICK}p"; fi ;;
  *) printf '%s\n' "${input%%$'\n'*}" ;;
esac
SH
cat > "$test_root/bin/fake-transcode" <<'SH'
#!/usr/bin/env bash
printf '%s\0' "$@" > "$TRANSCODE_ARGS"
SH
cat > "$test_root/bin/notify-send" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$NOTIFY_CALLS"
SH
cat > "$test_root/bin/file" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "${*: -1}" >> "$FILE_CALLS"
printf '%s\n' "${FILE_MIME:-application/octet-stream}"
SH
chmod +x "$test_root"/bin/*

export ROFI_STATE="$test_root/rofi-state" ROFI_ARGS="$test_root/rofi-args"
export ROFI_STDIN="$test_root/rofi-stdin" TRANSCODE_ARGS="$test_root/transcode-args"
export NOTIFY_CALLS="$test_root/notify-calls" FILE_CALLS="$test_root/file-calls"

pictures="$test_root/Pictures"
videos="$test_root/Videos"

make_files() { # make_files DIR NAME...
  local dir=$1 name
  shift
  for name in "$@"; do
    mkdir -p "$dir/$(dirname -- "$name")"
    : > "$dir/$name"
  done
}

run_menu() { # run_menu [VAR=value ...]; sets status
  rm -f "$ROFI_STATE" "$ROFI_ARGS" "$ROFI_STDIN" "$TRANSCODE_ARGS" "$NOTIFY_CALLS" "$FILE_CALLS"
  status=0
  env PATH="$test_root/bin:$PATH" XDG_RUNTIME_DIR="$test_root/runtime" \
    TRANSCODE_PICTURES_DIR="$pictures" TRANSCODE_VIDEOS_DIR="$videos" \
    TRANSCODE_BIN="$test_root/bin/fake-transcode" TRANSCODE_ROFI_THEME="$theme" \
    "$@" "$menu" > "$test_root/stdout" 2> "$test_root/stderr" || status=$?
}

# Rofi's arguments for one stage, one per line (NUL-separated in the log).
rofi_args() {
  awk -v stage="stage$1" 'BEGIN { RS = "\0" } $0 ~ /^stage[0-9]$/ { on = ($0 == stage); next } on { print }' "$ROFI_ARGS"
}

transcode_args() {
  tr '\0' '|' < "$TRANSCODE_ARGS"
}

# --- Odd names: the exact rows, in byte order (C locale), with escapes. ----
make_files "$pictures" 'a.png' 'B.JPG' '-dash.png' $'tab\there.jpg' $'cr\rhere.png' \
  'back\slash.png' $'new\nline.png' '雪.png' $'000001\tfake.png' 'sub dir/x y.webp' \
  '100%.png' 'star*[a]?.png' '.hidden.png' 'amp&ersand.png' '$HOME `x`.png' \
  $'sub dir/new\nname/in.tif' 'notes.txt' 'archive.png.bak'
ln -s a.png "$pictures/link.png"
make_files "$videos" 'clip.MP4' 'two.mkv'

expected=$(cat <<'EOF'
000001	Pictures/$HOME `x`.png
000002	Pictures/-dash.png
000003	Pictures/.hidden.png
000004	Pictures/000001	fake.png
000005	Pictures/100%.png
000006	Pictures/B.JPG
000007	Pictures/a.png
000008	Pictures/amp&ersand.png
000009	Pictures/back\slash.png
000010	Pictures/cr\rhere.png
000011	Pictures/new\nline.png
000012	Pictures/star*[a]?.png
000013	Pictures/sub dir/new\nname/in.tif
000014	Pictures/sub dir/x y.webp
000015	Pictures/tab	here.jpg
000016	Pictures/雪.png
000017	Videos/clip.MP4
000018	Videos/two.mkv
EOF
)
run_menu LC_ALL=C ROFI_CANCEL_AT=1 ROFI_PICK=1
assert_eq 0 "$status" 'cancel at stage 1 exit status'
assert_eq "$expected" "$(< "$ROFI_STDIN")" 'rows in C locale'
[[ "$(tail -c1 "$ROFI_STDIN" | od -An -c | tr -d ' ')" == '\n' ]] || fail 'list must end with a newline'
assert_eq 18 "$(wc -l < "$ROFI_STDIN")" 'one line per file'

# Rofi gets its usual arguments.
assert_eq $'-dmenu\n-i\n-matching\nfuzzy\n-sorting-method\nfzf\n-p\nTranscode\n-mesg\nChoose an image or video\n-theme\n'"$theme" \
  "$(rofi_args 1)" 'stage 1 rofi arguments'

# --- Selection: every row hands transcode exactly its own file. ------------
paths=(
  "$pictures"'/$HOME `x`.png' "$pictures/-dash.png" "$pictures/.hidden.png"
  "$pictures"$'/000001\tfake.png' "$pictures/100%.png" "$pictures/B.JPG" "$pictures/a.png"
  "$pictures/amp&ersand.png" "$pictures"'/back\slash.png' "$pictures"$'/cr\rhere.png'
  "$pictures"$'/new\nline.png' "$pictures/star*[a]?.png" "$pictures"$'/sub dir/new\nname/in.tif'
  "$pictures/sub dir/x y.webp" "$pictures"$'/tab\there.jpg' "$pictures/雪.png"
  "$videos/clip.MP4" "$videos/two.mkv"
)
for row in "${!paths[@]}"; do
  run_menu LC_ALL=C ROFI_PICK=$((row + 1))
  assert_eq 0 "$status" "row $((row + 1)) exit status"
  [[ -e "$TRANSCODE_ARGS" ]] || fail "row $((row + 1)) did not reach transcode"
  want_format='jpg'
  want_size='high'
  case "${paths[row]}" in *.MP4|*.mkv) want_format=mp4 want_size=4k ;; esac
  assert_eq "--copy|--notify|${paths[row]}|$want_format|$want_size|" "$(transcode_args)" "row $((row + 1)) transcode args"
  assert_eq '' "$(< "$test_root/stdout")" 'stdout stays empty'
  assert_eq '' "$(< "$test_root/stderr")" 'stderr stays empty'
done

# The prompts name the chosen file by its base name, newline included.
run_menu LC_ALL=C ROFI_PICK=11
assert_eq $'-dmenu\n-i\n-no-custom\n-p\nFormat\n-mesg\nnew\nline.png\n-theme\n'"$theme" \
  "$(rofi_args 2)" 'format prompt names the file'
assert_eq $'-dmenu\n-i\n-no-custom\n-p\nSize\n-mesg\njpg output\n-theme\n'"$theme" \
  "$(rofi_args 3)" 'size prompt names the format'

# --- Order follows the caller's locale, as `sort -z` always has. -----------
rm -rf "$pictures" "$videos"
make_files "$pictures" 'b.png' 'A.png' 'a.png' '_x.png' 'B.png' 'é.png' 'e.png' 'Z.png' 'z y.png'
make_files "$videos" 'v.mp4'
for loc in C C.UTF-8 en_US.UTF-8 "${LC_ALL:-${LANG:-C}}"; do
  run_menu LC_ALL="$loc" ROFI_CANCEL_AT=1 ROFI_PICK=1
  want=$(LC_ALL="$loc" find "$pictures" "$videos" -type f -print0 | LC_ALL="$loc" sort -z |
    tr '\0' '\n' | sed -e "s#^$pictures/#Pictures/#" -e "s#^$videos/#Videos/#" |
    awk '{ printf "%06d\t%s\n", NR, $0 }')
  assert_eq "$want" "$(< "$ROFI_STDIN")" "row order in $loc"
done

# --- A folder name with a backslash and an ampersand still shortens. -------
pictures="$test_root/Pic\\tures & co"
videos="$test_root/Vid\\eos"
make_files "$pictures" 'p.png' 'in/q.jpg'
make_files "$videos" 'r.mov'
run_menu LC_ALL=C ROFI_CANCEL_AT=1 ROFI_PICK=1
assert_eq $'000001\tPictures/in/q.jpg\n000002\tPictures/p.png\n000003\tVideos/r.mov' "$(< "$ROFI_STDIN")" 'odd folder names'
# A trailing slash on the folder leaves the full path, as before.
run_menu LC_ALL=C ROFI_CANCEL_AT=1 ROFI_PICK=1 TRANSCODE_PICTURES_DIR="$pictures/"
assert_eq $'000001\t'"$pictures"$'/in/q.jpg\n000002\t'"$pictures"$'/p.png\n000003\tVideos/r.mov' "$(< "$ROFI_STDIN")" 'trailing slash'

pictures="$test_root/Pictures"
videos="$test_root/Videos"
rm -rf "$test_root/Pic"* "$test_root/Vid"*

# --- Which file type goes to which prompt, and when `file` is asked. -------
make_files "$pictures" 'a.png'
make_files "$videos" 'b.mp4'
run_menu LC_ALL=C ROFI_PICK=1
assert_eq "--copy|--notify|$pictures/a.png|jpg|high|" "$(transcode_args)" 'image path'
[[ ! -e "$FILE_CALLS" ]] || fail 'file ran for an image extension'
run_menu LC_ALL=C ROFI_PICK=2
assert_eq "--copy|--notify|$videos/b.mp4|mp4|4k|" "$(transcode_args)" 'video path'
assert_eq "$videos/b.mp4" "$(< "$FILE_CALLS")" 'file ran once for the video'
# A video extension holding an image is still offered the image formats.
run_menu LC_ALL=C ROFI_PICK=2 FILE_MIME=image/png
assert_eq "--copy|--notify|$videos/b.mp4|jpg|high|" "$(transcode_args)" 'mime wins over a video extension'

# --- Cancelling or answering oddly never converts or complains. ------------
for cancel_at in 1 2 3; do
  run_menu LC_ALL=C ROFI_PICK=1 ROFI_CANCEL_AT=$cancel_at
  assert_eq 0 "$status" "cancel at stage $cancel_at exit status"
  [[ ! -e "$TRANSCODE_ARGS" ]] || fail "cancel at stage $cancel_at ran transcode"
  [[ ! -e "$NOTIFY_CALLS" ]] || fail "cancel at stage $cancel_at notified"
done
for reply in '' 'garbage' $'000000\tzero' $'000003\ttoo far' $'12\tshort' $'0000001\tlong' $'00000x\tletter'; do
  run_menu LC_ALL=C ROFI_REPLY="$reply"
  assert_eq 0 "$status" "reply [$reply] exit status"
  [[ ! -e "$TRANSCODE_ARGS" ]] || fail "reply [$reply] ran transcode"
  [[ ! -e "$NOTIFY_CALLS" ]] || fail "reply [$reply] notified"
  assert_eq 1 "$(< "$ROFI_STATE")" "reply [$reply] stops after stage 1"
done

# --- Bytes that are not text: spaces at the ends, invalid UTF-8, a long name. -
rm -rf "$pictures" "$videos"
long_name=$(printf 'x%.0s' {1..180}).png
make_files "$pictures" ' lead.png' 'a\nb.png' 'trail .png' 'weird.PnG' "$long_name" $'\xff\xfe.png'
make_files "$videos" 'v.mp4'
want_paths=("$pictures/ lead.png" "$pictures"'/a\nb.png' "$pictures/trail .png" "$pictures/weird.PnG" \
  "$pictures/$long_name" "$pictures"$'/\xff\xfe.png')
run_menu LC_ALL=C ROFI_CANCEL_AT=1 ROFI_PICK=1
want_rows=$(printf '000001\tPictures/ lead.png\n000002\tPictures/a\\nb.png\n000003\tPictures/trail .png\n000004\tPictures/weird.PnG\n000005\tPictures/%s\n000006\tPictures/\xff\xfe.png\n000007\tVideos/v.mp4' "$long_name")
assert_eq "$want_rows" "$(< "$ROFI_STDIN")" 'rows for odd bytes'
for row in "${!want_paths[@]}"; do
  run_menu LC_ALL=C ROFI_PICK=$((row + 1))
  assert_eq "--copy|--notify|${want_paths[row]}|jpg|high|" "$(transcode_args)" "odd bytes row $((row + 1))"
done

# --- Leaving early on a long list leaves nothing running or behind. --------
rm -rf "$pictures" "$videos"
mkdir -p "$pictures/big"
touch "$pictures"/big/img{1..8000}.jpg
make_files "$videos" 'v.mp4'
leftovers() {
  local f
  for f in /proc/[0-9]*/cmdline; do
    { tr '\0' ' ' < "$f"; echo; } 2> /dev/null
  done | grep -F -- "$test_root/runtime" | grep -vF 'grep -F' || true
}
run_menu LC_ALL=en_US.UTF-8 ROFI_NO_READ=1
assert_eq 0 "$status" 'Escape before the list is read: exit status'
assert_eq '' "$(leftovers)" 'a process was left running after Escape'
assert_eq '' "$(ls -A "$test_root/runtime")" 'runtime folder left behind after Escape'
[[ ! -e "$NOTIFY_CALLS" ]] || fail 'Escape before the list is read notified'
assert_eq stage1 "$(tr '\0' '\n' < "$ROFI_ARGS" | head -1)" 'only the list stage ran'

# --- A failing sort stops the menu quietly, as before. --------------------
mkdir -p "$test_root/shim"
printf '#!/bin/sh\nexit 2\n' > "$test_root/shim/sort"
chmod +x "$test_root/shim/sort"
run_menu LC_ALL=C ROFI_PICK=1 PATH="$test_root/shim:$test_root/bin:$PATH"
[[ "$status" != 0 ]] || fail 'a failing sort must fail the menu'
[[ ! -e "$ROFI_STATE" ]] || fail 'rofi opened after sort failed'
[[ ! -e "$TRANSCODE_ARGS" ]] || fail 'transcode ran after sort failed'
assert_eq '' "$(ls -A "$test_root/runtime")" 'runtime folder left behind after sort failed'
rm -rf "$test_root/shim"

# --- Nothing to show: say so, never open Rofi. ----------------------------
rm -rf "$pictures" "$videos"
run_menu LC_ALL=C ROFI_PICK=1
assert_eq 1 "$status" 'no folders exit status'
assert_eq 'Neither Pictures nor Videos exists' "$(sed 's/^-a Transcode -u critical Transcode //' "$NOTIFY_CALLS")" 'no folders message'
make_files "$pictures" 'notes.txt'
make_files "$videos" 'song.mp3'
run_menu LC_ALL=C ROFI_PICK=1
assert_eq 1 "$status" 'no media exit status'
assert_eq 'No supported images or videos found' "$(sed 's/^-a Transcode -u critical Transcode //' "$NOTIFY_CALLS")" 'no media message'
[[ ! -e "$ROFI_STATE" ]] || fail 'rofi opened with nothing to show'

# Nothing is left behind.
assert_eq '' "$(ls -A "$test_root/runtime")" 'runtime folder cleaned up'

printf 'ok: transcode menu fixtures\n'
