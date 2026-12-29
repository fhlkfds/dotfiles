#!/usr/bin/env bash
# install-satty-rail builds only the pinned commit, never breaks a working
# install, and the capture scripts pick the result up. Git and Cargo are stubs:
# no network, no build.
set -euo pipefail

repo_root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
install="$repo_root/satty/.local/bin/install-satty-rail"
patch="$repo_root/satty/.local/share/satty-rail/side-rail.patch"
test_root=$(mktemp -d -t satty-rail-test.XXXXXX)
trap 'rm -rf -- "$test_root"' EXIT

fail() {
  printf 'FAIL: %s\n' "$1" >&2
  exit 1
}

mkdir -p "$test_root/bin" "$test_root/home"
cat >"$test_root/bin/git" <<'SH2'
#!/usr/bin/env bash
printf 'git %s\n' "$*" >>"$CALLS"
[[ $* != *rev-parse* ]] || printf '%s\n' "${FIXTURE_COMMIT:-a10ea53b2e9504da8f616852553eabc8dc0142de}"
SH2
cat >"$test_root/bin/cargo" <<'SH2'
#!/usr/bin/env bash
printf 'cargo %s\n' "$*" >>"$CALLS"
[[ ${FIXTURE_BUILD:-ok} == ok ]] || exit 101
while (($#)); do [[ $1 != --target-dir ]] || target=$2; shift; done
mkdir -p "$target/release"
printf '#!/bin/sh\necho %s\n' "${FIXTURE_BUILD_NAME:-first}" >"$target/release/satty"
SH2
chmod +x "$test_root/bin/"*

export CALLS="$test_root/calls" HOME="$test_root/home" XDG_CACHE_HOME="$test_root/cache"
export SATTY_RAIL_GIT="$test_root/bin/git" SATTY_RAIL_CARGO="$test_root/bin/cargo"
built="$HOME/.local/lib/satty-rail/satty"
: >"$CALLS"

# Dry run: every step shown, nothing run or written.
output=$("$install" --dry-run)
[[ $output == *'fetch --quiet --depth 1 https://github.com/Satty-org/Satty.git a10ea53b2e9504da8f616852553eabc8dc0142de'* ]] ||
  fail "dry run does not fetch the pinned commit: $output"
[[ $output == *"apply $patch"* && $output == *'build --release --locked'* ]] || fail "dry run misses a step: $output"
[[ ! -s $CALLS && ! -e $built && ! -e $XDG_CACHE_HOME ]] || fail 'dry run changed something'

status=0; "$install" --nonsense >/dev/null 2>&1 || status=$?
[[ $status == 2 ]] || fail "a bad argument exited $status, not 2"
! SATTY_RAIL_PIN=v0.23.1 "$install" >/dev/null 2>&1 || fail 'a tag was accepted as the pin'

# A different commit than the pinned one must not get built.
! FIXTURE_COMMIT=ffffffffffffffffffffffffffffffffffffffff "$install" >/dev/null 2>&1 ||
  fail 'a wrong commit was built'
! grep -q '^cargo' "$CALLS" || fail 'cargo ran on a wrong commit'

"$install" >/dev/null || fail 'install failed'
[[ $("$built") == first ]] || fail 'the build was not installed'
[[ -z $(ls -A "$XDG_CACHE_HOME") ]] || fail 'the build folder was left behind'

: >"$CALLS"
[[ $("$install") == *'already current'* && ! -s $CALLS ]] || fail 'an up-to-date install was rebuilt'

# A new patch needs a rebuild; if that fails, the old editor keeps working.
cp "$patch" "$test_root/new.patch"
printf '\n' >>"$test_root/new.patch"
export SATTY_RAIL_PATCH="$test_root/new.patch"
! FIXTURE_BUILD=broken "$install" >/dev/null 2>&1 || fail 'a failed build reported success'
[[ $("$built") == first ]] || fail 'a failed build replaced the working editor'
FIXTURE_BUILD_NAME=second "$install" >/dev/null || fail 'the new patch did not build'
[[ $("$built") == second ]] || fail 'the new build was not installed'
unset SATTY_RAIL_PATCH

git apply --numstat "$patch" >"$test_root/numstat" || fail 'the patch is malformed'
grep -q 'src/ui/side_rail.rs' "$test_root/numstat" || fail 'the patch has no side rail'

# The capture scripts use the build once it exists, and an override still wins.
# shellcheck disable=SC2016 # Expansion happens in the inner shell.
editor() { bash -c 'source "$1"; printf "%s" "${SCREENSHOT_EDITOR%% *}"' _ "$repo_root/hypr/.config/hypr/scripts/capture/config.sh"; }
[[ $(editor) == "$built" ]] || fail "capture does not use the side rail build: $(editor)"
[[ $(SCREENSHOT_EDITOR='swappy -f' editor) == swappy ]] || fail 'SCREENSHOT_EDITOR no longer overrides the editor'
rm "$built"
[[ $(editor) == satty ]] || fail 'capture does not fall back to stock Satty'

# Satty shows a random letter for a tool that has two, so every default letter
# that was replaced must be unbound.
python3 - "$repo_root/satty/.config/satty/config.toml" <<'PY' || fail 'config.toml has a wrong shortcut'
import sys, tomllib
keys = tomllib.load(open(sys.argv[1], "rb"))["keybinds"]
defaults = {"arrow": "z", "line": "i", "marker": "m"}
tools = [tool for tool in keys.values() if tool != "none"]
assert len(tools) == len(set(tools)), "a tool has two letters"
for tool, old in defaults.items():
    assert tool not in tools or keys.get(old) == "none", f"{old} still selects {tool}"
PY

printf 'satty side rail checks passed\n'
