#!/usr/bin/env bash
# The zshrc banner must keep printing before Powerlevel10k's instant prompt, and
# its fast path (manifest + sprite file, no Python) must act like
# `pokemon-colorscripts --no-title -s -r`: a random small shiny default form from
# the CLI's default range, piped unchanged into a fresh Fastfetch. Unknown layouts
# fall back to the real CLI. Runs the banner block of zsh/.zshrc, alone, under
# `zsh -f` with stub tools and synthetic data; no user config is read.
# ZSHRC_BANNER_ZSH overrides the zsh binary; ZSHRC_BANNER_MODULE_PATH sets zsh's
# module_path for a relocated install.
set -euo pipefail

repo_root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
zshrc=$repo_root/zsh/.zshrc
zsh_bin=${ZSHRC_BANNER_ZSH:-zsh}
test_root=$(mktemp -d -t zsh-pokemon-banner-test.XXXXXX)
trap 'rm -rf -- "$test_root"' EXIT

fail() {
  printf 'FAIL: %s\n' "$1" >&2
  exit 1
}

command -v "$zsh_bin" >/dev/null 2>&1 || {
  printf 'skip: zsh is not installed\n'
  exit 0
}
jq_bin=$(command -v jq) || {
  printf 'skip: jq is not installed\n'
  exit 0
}
cat_bin=$(command -v cat)
zsh_bin=$(command -v "$zsh_bin")

# --- the banner block must sit before instant prompt and be the only printer ---
instant_line=$(grep -n 'Enable Powerlevel10k instant prompt' "$zshrc" | head -n1 | cut -d: -f1)
[[ -n $instant_line ]] || fail 'instant prompt marker not found in zshrc'
banner_block=$test_root/banner.zsh
head -n "$((instant_line - 1))" "$zshrc" >"$banner_block"
grep -q 'fastfetch' "$banner_block" || fail 'banner is not before instant prompt'
if tail -n +"$instant_line" "$zshrc" | grep -v '^[[:space:]]*#' | grep -E 'fastfetch|pokemon-colorscripts' >/dev/null; then
  fail 'banner output appears after instant prompt'
fi

# --- fixture builders ---
home=$test_root/home
mkdir -p "$home"
expected_args=(-c "$home/.config/fastfetch/config-pokemon.jsonc" --logo-type file-raw --logo-height 10 --logo-width 5 --logo -)

# new_case <name> -> sets $case_dir, $bin (stubs), $pkg (package dir) and a good layout.
new_case() {
  case_dir=$test_root/$1
  bin=$case_dir/bin
  pkg=$case_dir/opt/pokemon-colorscripts
  mkdir -p "$bin" "$pkg/colorscripts/small/shiny" "$pkg/colorscripts/small/regular"
  cat >"$bin/fastfetch" <<SH
#!/bin/bash
printf '%s\n' "\$@" >"$case_dir/ff.args"
$cat_bin >"$case_dir/ff.stdin"
echo FASTFETCH-OUTPUT
SH
  cat >"$pkg/pokemon-colorscripts.py" <<'PY'
#!/bin/bash
# stand-in for the upstream CLI; the default range lines mirror upstream:
#   const="1-8"
#   "8": (810, 3),
printf '%s\n' "$*" >>"$CASE_DIR/cli.calls"
printf 'CLI-ART\n'
PY
  chmod +x "$bin/fastfetch" "$pkg/pokemon-colorscripts.py"
  ln -s "$jq_bin" "$bin/jq"
  ln -s "$pkg/pokemon-colorscripts.py" "$bin/pokemon-colorscripts"
  cat >"$pkg/pokemon.json" <<'JSON'
[
  {"name": "alpha",   "forms": ["regular"]},
  {"name": "beta",    "forms": ["regular", "mega"]},
  {"name": "mr-mime", "forms": ["regular"]},
  {"name": "delta",   "forms": ["regular"]},
  {"name": "echo",    "forms": ["regular"]}
]
JSON
  local n
  for n in alpha beta mr-mime delta echo beta-mega; do
    printf 'shiny-%s\n' "$n" >"$pkg/colorscripts/small/shiny/$n"
    printf 'regular-%s\n' "$n" >"$pkg/colorscripts/small/regular/$n"
  done
}

# run_banner [probe]: runs the block; stdout -> $case_dir/out, stderr -> $case_dir/err.
# Leaves $case_dir/ff.args, ff.stdin, cli.calls from the stubs. probe=1 prints the
# parameters and options the block added or changed.
run_banner() {
  rm -f "$case_dir/ff.args" "$case_dir/ff.stdin" "$case_dir/cli.calls"
  local probe=${1:-}
  env -i HOME="$home" PATH="$bin" CASE_DIR="$case_dir" MODPATH="${ZSHRC_BANNER_MODULE_PATH:-}" \
    "$zsh_bin" -f -c '
      [[ -z $MODPATH ]] || module_path=($MODPATH)
      before= opts_before=; : $commands
      before=${(j: :)${(ok)parameters}}; opts_before=$(setopt)
      source "$1"
      if [[ -n $2 ]]; then
        [[ ${(j: :)${(ok)parameters}} == "$before" ]] || print -u2 "LEAKED-PARAMS"
        [[ $(setopt) == "$opts_before" ]] || print -u2 "LEAKED-OPTIONS"
      fi' zsh "$banner_block" "$probe" >"$case_dir/out" 2>"$case_dir/err"
}

check_fastfetch_call() {
  [[ -f $case_dir/ff.args ]] || fail "$1: fastfetch did not run"
  [[ $(cat "$case_dir/ff.args") == "$(printf '%s\n' "${expected_args[@]}")" ]] || fail "$1: fastfetch args changed: $(cat "$case_dir/ff.args")"
  [[ $(cat "$case_dir/out") == FASTFETCH-OUTPUT ]] || fail "$1: unexpected stdout: $(cat "$case_dir/out")"
  [[ ! -s $case_dir/err ]] || fail "$1: unexpected stderr: $(cat "$case_dir/err")"
}

expect_fallback() {
  check_fastfetch_call "$1"
  [[ $(cat "$case_dir/cli.calls") == '--no-title -s -r' ]] || fail "$1: CLI not run with original args: $(cat "$case_dir/cli.calls" 2>/dev/null)"
  [[ $(cat "$case_dir/ff.stdin") == CLI-ART ]] || fail "$1: fastfetch did not get CLI output"
}

# --- fast path: exact bytes, args, no CLI, no extra output, no leaked state ---
new_case fast # range of 1: alpha is the only eligible name
# Odd sprite: escapes, backslashes, leading spaces, blank lines, no trailing newline.
printf '\033[38;5;1m  \\_/ \033[0m\n\n  x' >"$pkg/colorscripts/small/shiny/alpha"
for n in beta mr-mime delta echo; do rm "$pkg/colorscripts/small/shiny/$n"; done
sed -i 's/^#   "8": (810, 3),/#   "8": (810, 1),/' "$pkg/pokemon-colorscripts.py"
run_banner 1
check_fastfetch_call fast
[[ ! -e $case_dir/cli.calls ]] || fail 'fast path ran the CLI'
printf '\033[38;5;1m  \\_/ \033[0m\n\n  x\n' >"$case_dir/want"
cmp -s "$case_dir/want" "$case_dir/ff.stdin" || fail 'fast path sprite bytes differ from the CLI output (file + one newline)'

# A sprite that already ends in a newline gets exactly one more, like Python's print.
printf 'two\nlines\n' >"$pkg/colorscripts/small/shiny/alpha"
run_banner
printf 'two\nlines\n\n' >"$case_dir/want"
cmp -s "$case_dir/want" "$case_dir/ff.stdin" || fail 'trailing-newline sprite not printed as file + newline'

# --- random eligibility: only the first N names, small shiny, default form ---
new_case range
declare -A seen=()
for _ in $(seq 1 90); do
  run_banner
  check_fastfetch_call range
  [[ ! -e $case_dir/cli.calls ]] || fail 'range: fast path ran the CLI'
  seen[$(cat "$case_dir/ff.stdin")]=1
done
for want in shiny-alpha shiny-beta shiny-mr-mime; do
  [[ -n ${seen[$want]:-} ]] || fail "range: $want never chosen in 90 runs"
done
for key in "${!seen[@]}"; do
  case $key in shiny-alpha | shiny-beta | shiny-mr-mime) ;; *) fail "range: ineligible sprite chosen: $key" ;; esac
done

# --- fallbacks: real CLI, same args, nothing left behind ---
new_case wrapper # a wrapper script is not the known package layout
rm "$bin/pokemon-colorscripts"
printf '#!/bin/bash\nprintf "%%s\\n" "$*" >>"$CASE_DIR/cli.calls"\nprintf "CLI-ART\\n"\n' >"$bin/pokemon-colorscripts"
chmod +x "$bin/pokemon-colorscripts"
run_banner 1
expect_fallback wrapper

new_case no-manifest
rm "$pkg/pokemon.json"
run_banner 1
expect_fallback no-manifest

new_case no-jq
rm "$bin/jq"
run_banner 1
expect_fallback no-jq

new_case no-sprite
rm "$pkg/colorscripts/small/shiny/"*
run_banner 1
expect_fallback no-sprite

new_case bad-name # a manifest name that could escape the sprite directory
printf '[{"name":"../../x","forms":["regular"]},{"name":"../../x","forms":["regular"]},{"name":"../../x","forms":["regular"]}]' >"$pkg/pokemon.json"
printf 'escaped\n' >"$pkg/colorscripts/x" # what ../../x would reach
run_banner 1
expect_fallback bad-name

new_case short-manifest # default range runs past the manifest
printf '[]' >"$pkg/pokemon.json"
run_banner 1
expect_fallback short-manifest

new_case changed-range # a CLI whose default range changed
sed -i 's/const="1-8"/const="1-9"/' "$pkg/pokemon-colorscripts.py"
run_banner 1
expect_fallback changed-range

new_case no-range-line
sed -i 's/^#   "8": (810, 3),//' "$pkg/pokemon-colorscripts.py"
run_banner 1
expect_fallback no-range-line

new_case no-cli # nothing installed: same failure the old line gave, banner still pipes
rm "$bin/pokemon-colorscripts"
run_banner
[[ -f $case_dir/ff.args ]] || fail 'no-cli: fastfetch did not run'

printf 'ok   zsh pokemon banner\n'
