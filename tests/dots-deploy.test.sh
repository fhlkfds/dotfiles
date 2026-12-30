#!/usr/bin/env bash

set -euo pipefail

fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }

repo_root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
dots=$repo_root/dots/.local/bin/dots
test_root=$(mktemp -d)
trap 'rm -rf "$test_root"' EXIT

fixture_home="$test_root/home with quote's"
fixture_repo="$test_root/repository outside home"
fixture_state="$test_root/state with quote's/dots/last-deployed"
fixture_system_root="$test_root/system root"
stub_bin=$test_root/bin
calls=$test_root/calls
mkdir -p "$fixture_repo" "$stub_bin"

git -C "$fixture_repo" init -q
git -C "$fixture_repo" config user.name 'Dots Test'
git -C "$fixture_repo" config user.email dots@example.invalid
mkdir -p "$fixture_repo/alpha/.config/alpha" \
  "$fixture_repo/hypr/.config/hypr" "$fixture_repo/hypr/.config/hypr/scripts" \
  "$fixture_repo/quickshell/.config/quickshell" \
  "$fixture_repo/neovim/.config/nvim" "$fixture_repo/.claude/skills" \
  "$fixture_repo/wallpaper/theme" "$fixture_repo/dots/.local/bin" "$fixture_repo/docs" \
  "$fixture_repo/tests" "$fixture_repo/system/greetd" \
  "$fixture_repo/system/pam.d"
printf 'one\n' > "$fixture_repo/alpha/.config/alpha/config"
printf 'one\n' > "$fixture_repo/hypr/.config/hypr/config"
printf 'one\n' > "$fixture_repo/quickshell/.config/quickshell/shell.qml"
cat > "$fixture_repo/hypr/.config/hypr/scripts/shell-reload.sh" <<'STUB'
#!/usr/bin/env bash
printf 'shell-reload\n' >> "$DOTS_TEST_CALLS"
STUB
chmod +x "$fixture_repo/hypr/.config/hypr/scripts/shell-reload.sh"
printf 'one\n' > "$fixture_repo/neovim/.config/nvim/init.lua"
printf 'one\n' > "$fixture_repo/wallpaper/theme/wallpaper"
printf 'docs\n' > "$fixture_repo/docs/guide"
printf 'skill\n' > "$fixture_repo/.claude/skills/example"
printf 'tests\n' > "$fixture_repo/tests/example"
printf 'config\n' > "$fixture_repo/system/greetd/config.toml"
printf 'pam sudo\n' > "$fixture_repo/system/pam.d/sudo"
printf 'pam lock\n' > "$fixture_repo/system/pam.d/hyprlock"
cp "$dots" "$fixture_repo/dots/.local/bin/dots"
chmod +x "$fixture_repo/dots/.local/bin/dots"
git -C "$fixture_repo" add .
git -C "$fixture_repo" commit -qm initial
initial_sha=$(git -C "$fixture_repo" rev-parse HEAD)

run_dots() {
  HOME=$fixture_home DOTS_REPO=$fixture_repo DOTS_STATE_FILE=$fixture_state \
    DOTS_SYSTEM_ROOT=$fixture_system_root PATH="$stub_bin:/usr/bin:/bin" \
    DOTS_TEST_CALLS=$calls "$dots" deploy "$@"
}

# A first deployment plans every package, excludes non-packages, and mutates
# neither state nor the system during a dry run.
output=$(run_dots --dry-run)
[[ $output == *'Notice: no previous deployment record; deploying all packages.'* ]] ||
  fail 'first-run notice missing'
[[ $output == *'  - alpha'* && $output == *'  - hypr'* ]] ||
  fail 'first-run package plan incomplete'
[[ $output == *'neovim skipped: requires manual stow - see README.'* ]] ||
  fail 'manual-package skip notice missing'
[[ $output != *'  - neovim'* ]] || fail 'neovim was not skipped by default'
[[ $output != *'  - docs'* && $output != *'  - tests'* && $output != *'  - system'* &&
  $output != *'  - wallpaper'* ]] ||
  fail 'excluded directory appeared as a package'
# Stowing .claude would link its skills/ and worktrees/ straight into $HOME.
[[ $output != *.claude* ]] || fail '.claude was treated as a package'
[[ ! -e $fixture_state && ! -e $calls ]] || fail 'dry run changed fixture state'

# Even an opt-in system dry run only prints commands.
output=$(run_dots --dry-run --system --yes)
[[ $output == *'sudo install -m 0644 system/greetd/config.toml'* ]] ||
  fail 'system dry-run plan is incomplete'
[[ $output == *'hardcode host identity pam://Kelper'* ]] ||
  fail 'system identity warning missing'
[[ ! -e $fixture_state && ! -e $calls ]] || fail 'system dry run changed fixture state'

if output=$(run_dots --system 2>&1); then
  fail '--system without --yes unexpectedly succeeded'
fi
[[ $output == *'--system requires explicit confirmation with --yes'* ]] ||
  fail '--system confirmation error missing'

# Git is mandatory, and its absence fails before any plan or mutation.
mkdir -p "$test_root/no-git"
ln -s "$(command -v bash)" "$test_root/no-git/bash"
if output=$(HOME=$fixture_home DOTS_REPO=$fixture_repo DOTS_STATE_FILE=$fixture_state \
  PATH=$test_root/no-git "$dots" deploy --dry-run 2>&1); then
  fail 'missing git unexpectedly succeeded'
fi
[[ $output == *'git is required'* ]] || fail 'missing git error was not clear'

# Only a changed top-level package is selected; docs and system remain outside
# the default deployment.
mkdir -p "$(dirname "$fixture_state")"
chmod 0700 "$(dirname "$fixture_state")"
printf '%s\n' "$initial_sha" > "$fixture_state"
printf 'two\n' >> "$fixture_repo/alpha/.config/alpha/config"
printf 'more docs\n' >> "$fixture_repo/docs/guide"
printf 'new pam\n' >> "$fixture_repo/system/pam.d/sudo"
git -C "$fixture_repo" add .
git -C "$fixture_repo" commit -qm changed
changed_sha=$(git -C "$fixture_repo" rev-parse HEAD)
output=$(run_dots --dry-run)
[[ $output == *'  - alpha'* ]] || fail 'changed package missing from plan'
[[ $output != *'  - hypr'* && $output != *'  - system'* ]] ||
  fail 'unchanged or excluded package appeared in diff plan'
[[ $(<"$fixture_state") == "$initial_sha" ]] || fail 'dry run updated state'

# --all overrides the diff.
output=$(run_dots --dry-run --all)
[[ $output == *'Notice: --all selected; deploying all packages.'* ]] ||
  fail '--all notice missing'
[[ $output == *'  - alpha'* && $output == *'  - hypr'* && $output == *'  - neovim'* ]] ||
  fail '--all package plan incomplete'
[[ $output == *'stow --restow --no-folding --target'* ]] ||
  fail '--all no-folding plan missing'
[[ $output != *'  - wallpaper'* ]] || fail '--all tried to stow wallpaper'
[[ $output != *.claude* ]] || fail '--all tried to stow .claude'

cat > "$stub_bin/stow" <<'STUB'
#!/usr/bin/env bash
printf 'stow cwd=%q' "$PWD" >> "$DOTS_TEST_CALLS"
printf ' arg=%q' "$@" >> "$DOTS_TEST_CALLS"
printf '\n' >> "$DOTS_TEST_CALLS"
STUB
cat > "$stub_bin/pgrep" <<'STUB'
#!/usr/bin/env bash
exit "${DOTS_TEST_PGREP_RC:-1}"
STUB
cat > "$stub_bin/hyprctl" <<'STUB'
#!/usr/bin/env bash
printf 'hyprctl arg=%q\n' "$1" >> "$DOTS_TEST_CALLS"
STUB
cat > "$stub_bin/sudo" <<'STUB'
#!/usr/bin/env bash
printf 'sudo' >> "$DOTS_TEST_CALLS"
printf ' arg=%q' "$@" >> "$DOTS_TEST_CALLS"
printf '\n' >> "$DOTS_TEST_CALLS"
"$@"
STUB
chmod +x "$stub_bin/stow" "$stub_bin/pgrep" "$stub_bin/hyprctl" "$stub_bin/sudo"

# A new state directory is created privately and receives the deployed commit.
fresh_state="$test_root/fresh state/dots/last-deployed"
: > "$calls"
HOME=$fixture_home DOTS_REPO=$fixture_repo DOTS_STATE_FILE=$fresh_state \
  PATH="$stub_bin:/usr/bin:/bin" DOTS_TEST_CALLS=$calls "$dots" deploy --all >/dev/null
[[ $(<"$fresh_state") == "$changed_sha" ]] || fail 'new state file did not record HEAD'
[[ $(stat -c '%a' "$(dirname "$fresh_state")") == 700 ]] ||
  fail 'new state directory mode is not 0700'

# A successful fixture deployment invokes the stub from the fixture repo and
# records HEAD. No real stow or Hyprland command is reachable.
: > "$calls"
run_dots >/dev/null
printf -v fixture_repo_q '%q' "$fixture_repo"
grep -F "stow cwd=$fixture_repo_q arg=--restow" "$calls" >/dev/null ||
  fail 'stow invocation was not rooted in the repository'
printf -v fixture_home_q '%q' "$fixture_home"
grep -F "arg=--target arg=$fixture_home_q arg=alpha" "$calls" >/dev/null ||
  fail 'repository outside HOME was not explicitly targeted at HOME'
[[ $(<"$fixture_state") == "$changed_sha" ]] || fail 'successful deploy did not record HEAD'

# An explicitly requested manual package uses the safe no-folding path.
: > "$calls"
run_dots --no-folding-pkg neovim >/dev/null
grep -F "arg=--restow arg=--no-folding arg=--target arg=$fixture_home_q arg=neovim" \
  "$calls" >/dev/null || fail 'explicit neovim deployment omitted --no-folding'

# A live fixture Hyprland session reloads only after hypr is deployed.
printf '%s\n' "$changed_sha" > "$fixture_state"
printf 'two\n' >> "$fixture_repo/hypr/.config/hypr/config"
git -C "$fixture_repo" add .
git -C "$fixture_repo" commit -qm hypr
: > "$calls"
DOTS_TEST_PGREP_RC=0 run_dots >/dev/null
grep -Fx 'hyprctl arg=reload' "$calls" >/dev/null || fail 'live Hyprland was not reloaded'

# Deploying quickshell into a live session restarts the shell, which also
# reloads Hyprland, so the bare hyprctl reload must not run as well.
printf '%s\n' "$(git -C "$fixture_repo" rev-parse HEAD)" > "$fixture_state"
printf 'two\n' >> "$fixture_repo/quickshell/.config/quickshell/shell.qml"
printf 'three\n' >> "$fixture_repo/hypr/.config/hypr/config"
git -C "$fixture_repo" add .
git -C "$fixture_repo" commit -qm quickshell
: > "$calls"
DOTS_TEST_PGREP_RC=0 run_dots >/dev/null
grep -Fx 'shell-reload' "$calls" >/dev/null || fail 'Quickshell was not restarted'
! grep -Fx 'hyprctl arg=reload' "$calls" >/dev/null ||
  fail 'Hyprland was reloaded twice alongside the shell restart'

# Without a live session, neither the compositor nor the shell is touched.
printf '%s\n' "$(git -C "$fixture_repo" rev-parse HEAD)" > "$fixture_state"
printf 'three\n' >> "$fixture_repo/quickshell/.config/quickshell/shell.qml"
git -C "$fixture_repo" add .
git -C "$fixture_repo" commit -qm quickshell-again
: > "$calls"
run_dots >/dev/null
! grep -Fx 'shell-reload' "$calls" >/dev/null ||
  fail 'the shell was restarted without a live session'

# The plan names the restart before it happens.
printf '%s\n' "$(git -C "$fixture_repo" rev-parse HEAD~1)" > "$fixture_state"
output=$(run_dots --dry-run)
[[ $output == *'restart Quickshell if a session is live'* ]] ||
  fail 'the plan does not mention the Quickshell restart'
printf '%s\n' "$(git -C "$fixture_repo" rev-parse HEAD)" > "$fixture_state"

# `update` fast-forwards from the configured upstream, then deploys exactly the
# package changed by that incoming commit.
remote_repo="$test_root/remote.git"
upstream_repo="$test_root/upstream"
git clone -q --bare "$fixture_repo" "$remote_repo"
branch=$(git -C "$fixture_repo" branch --show-current)
git -C "$fixture_repo" remote add origin "$remote_repo"
git -C "$fixture_repo" push -q -u origin "$branch"
git clone -q "$remote_repo" "$upstream_repo"
git -C "$upstream_repo" config user.name 'Dots Upstream'
git -C "$upstream_repo" config user.email upstream@example.invalid
printf 'upstream update\n' >> "$upstream_repo/alpha/.config/alpha/config"
git -C "$upstream_repo" add alpha/.config/alpha/config
git -C "$upstream_repo" commit -qm upstream-update
upstream_sha=$(git -C "$upstream_repo" rev-parse HEAD)
git -C "$upstream_repo" push -q origin "$branch"
printf '%s\n' "$changed_sha" > "$fixture_state"
: > "$calls"
run_dots_update() {
  HOME=$fixture_home DOTS_REPO=$fixture_repo DOTS_STATE_FILE=$fixture_state \
    DOTS_SYSTEM_ROOT=$fixture_system_root PATH="$stub_bin:/usr/bin:/bin" \
    DOTS_TEST_CALLS=$calls "$dots" update
}
run_dots_update >/dev/null
[[ $(git -C "$fixture_repo" rev-parse HEAD) == "$upstream_sha" ]] ||
  fail 'update did not fast-forward to the upstream commit'
grep -F "arg=alpha" "$calls" >/dev/null || fail 'update did not deploy the changed package'
[[ $(<"$fixture_state") == "$upstream_sha" ]] || fail 'update did not record the pulled commit'

# A branch pushed without -u has no upstream; update pulls the same-named
# remote branch instead of stopping at git's "no tracking information" error.
git -C "$fixture_repo" switch -q -c feature-no-upstream
git -C "$upstream_repo" fetch -q origin
git -C "$upstream_repo" switch -q -c feature-no-upstream "origin/$branch"
printf 'feature update\n' >> "$upstream_repo/alpha/.config/alpha/config"
git -C "$upstream_repo" commit -qam feature-update
feature_sha=$(git -C "$upstream_repo" rev-parse HEAD)
git -C "$upstream_repo" push -q origin feature-no-upstream
! git -C "$fixture_repo" rev-parse --verify --quiet '@{upstream}' >/dev/null 2>&1 ||
  fail 'fixture feature branch unexpectedly has an upstream'
: > "$calls"
output=$(run_dots_update)
[[ $output == *'feature-no-upstream has no upstream; pulling origin/feature-no-upstream.'* ]] ||
  fail 'update did not explain the no-upstream fallback'
[[ $(git -C "$fixture_repo" rev-parse HEAD) == "$feature_sha" ]] ||
  fail 'update did not fast-forward a branch without an upstream'
grep -F "arg=alpha" "$calls" >/dev/null || fail 'no-upstream update did not deploy'
[[ $(<"$fixture_state") == "$feature_sha" ]] ||
  fail 'no-upstream update did not record the pulled commit'

# A branch that exists only locally skips the pull and still deploys.
git -C "$fixture_repo" switch -q -c local-only
printf 'local work\n' >> "$fixture_repo/alpha/.config/alpha/config"
git -C "$fixture_repo" commit -qam local-work
local_sha=$(git -C "$fixture_repo" rev-parse HEAD)
: > "$calls"
output=$(run_dots_update)
[[ $output == *'local-only has no upstream and is not on origin; skipping pull'* ]] ||
  fail 'update did not explain skipping the pull for a local-only branch'
grep -F "arg=alpha" "$calls" >/dev/null || fail 'local-only update did not deploy'
[[ $(<"$fixture_state") == "$local_sha" ]] ||
  fail 'local-only update did not record the checkout'

# An unreachable remote fails instead of being mistaken for a missing branch.
git -C "$fixture_repo" remote set-url origin "$test_root/missing.git"
if output=$(run_dots_update 2>&1); then
  fail 'update with an unreachable remote unexpectedly succeeded'
fi
[[ $output == *"cannot reach remote 'origin'"* ]] ||
  fail 'unreachable remote error was not clear'

# A detached HEAD deploys the checkout without querying the remote, which is
# still unreachable here.
git -C "$fixture_repo" switch -q --detach "$feature_sha"
: > "$calls"
output=$(run_dots_update)
[[ $output == *'HEAD is detached; skipping pull'* ]] ||
  fail 'update did not explain skipping the pull for a detached HEAD'
grep -F "arg=alpha" "$calls" >/dev/null || fail 'detached update did not deploy'
[[ $(<"$fixture_state") == "$feature_sha" ]] ||
  fail 'detached update did not record the checkout'
git -C "$fixture_repo" remote set-url origin "$remote_repo"

# An upstream that is configured but gone from the remote still fails the
# pull rather than passing for a local-only branch.
git -C "$fixture_repo" switch -q local-only
git -C "$fixture_repo" config branch.local-only.remote origin
git -C "$fixture_repo" config branch.local-only.merge refs/heads/local-only
printf '%s\n' "$local_sha" > "$fixture_state"
if output=$(run_dots_update 2>&1); then
  fail 'update with a gone upstream unexpectedly succeeded'
fi
[[ $output == *'git pull --ff-only failed'* && $output != *'skipping pull'* ]] ||
  fail 'gone upstream was mistaken for a local-only branch'
[[ $(<"$fixture_state") == "$local_sha" ]] || fail 'gone-upstream update advanced state'
git -C "$fixture_repo" switch -q "$branch"

# --system backs up every existing target before installing mode 0644 files.
mkdir -p "$fixture_system_root/etc/greetd" "$fixture_system_root/etc/pam.d"
printf 'old greetd\n' > "$fixture_system_root/etc/greetd/config.toml"
printf 'old sudo\n' > "$fixture_system_root/etc/pam.d/sudo"
printf 'old lock\n' > "$fixture_system_root/etc/pam.d/hyprlock"
: > "$calls"
output=$(run_dots --system --yes)
grep -F 'sudo arg=install arg=-m arg=0644' "$calls" >/dev/null ||
  fail '--system did not use install mode 0644'
[[ $(grep -c '^sudo arg=install ' "$calls") == 3 ]] ||
  fail '--system did not install all templates'
[[ $(grep -c '^sudo arg=cp arg=-a arg=-- ' "$calls") == 3 ]] ||
  fail '--system did not back up all existing targets'
grep -F 'sudo arg=mkdir arg=-p arg=--' "$calls" >/dev/null ||
  fail '--system did not create the greetd directory'
[[ $output == *'Rollback instructions:'* && $output == *'.pre-dots.'* ]] ||
  fail '--system did not print backup and rollback details'
[[ -n $(find "$fixture_system_root/etc" -type f -name '*.pre-dots.*' -print -quit) ]] ||
  fail '--system did not retain fixture backups'

# An autostash that pops back with conflicts leaves markers in the work tree.
# Deploying that would hand Quickshell a Bar.qml it cannot parse, so deploy
# (and its dry run) refuses before stowing anything.
printf '%s\n' "$initial_sha" > "$fixture_state"
conflict_file=quickshell/.config/quickshell/shell.qml
printf 'local edit\n' > "$fixture_repo/$conflict_file"
git -C "$fixture_repo" stash push -q -m dots-test-conflict
printf 'upstream edit\n' > "$fixture_repo/$conflict_file"
git -C "$fixture_repo" commit -qam upstream-edit
conflict_head=$(git -C "$fixture_repo" rev-parse HEAD)
git -C "$fixture_repo" stash pop -q >/dev/null 2>&1 || true
grep -q '^<<<<<<<' "$fixture_repo/$conflict_file" || fail 'fixture conflict was not created'
: > "$calls"
for mode in --dry-run ''; do
  if output=$(run_dots $mode 2>&1); then
    fail "deploy ${mode:-(live)} succeeded with an unmerged file"
  fi
  [[ $output == *'unresolved merge conflicts'* && $output == *"$conflict_file"* ]] ||
    fail "deploy ${mode:-(live)} did not name the conflicted file: $output"
done
[[ ! -s $calls ]] || fail 'deploy stowed or reloaded despite a conflict'
[[ $(<"$fixture_state") == "$initial_sha" ]] || fail 'conflicted deploy advanced state'

# Staging the file clears git's unmerged flag but not the markers.
git -C "$fixture_repo" add "$conflict_file"
if output=$(run_dots 2>&1); then
  fail 'deploy succeeded with staged conflict markers'
fi
[[ $output == *'unresolved merge conflicts'* && $output == *"$conflict_file"* ]] ||
  fail "staged conflict markers were not reported: $output"
[[ ! -s $calls ]] || fail 'deploy stowed despite staged conflict markers'
git -C "$fixture_repo" reset -q --hard "$conflict_head"
git -C "$fixture_repo" stash drop -q 2>/dev/null || true

# A stow conflict fails, explains recovery, and leaves the state SHA untouched.
cat > "$stub_bin/stow" <<'STUB'
#!/usr/bin/env bash
printf 'existing target is not owned by stow\n' >&2
exit 1
STUB
printf '%s\n' "$initial_sha" > "$fixture_state"
if output=$(run_dots 2>&1); then
  fail 'stow conflict unexpectedly succeeded'
fi
[[ $output == *"stow failed for 'alpha'"* && $output == *'not adopted or overwritten'* ]] ||
  fail 'stow conflict was not reported clearly'
[[ $(<"$fixture_state") == "$initial_sha" ]] || fail 'failed deploy advanced state'

# Script dependencies: whatever setup/manifests/scripts.txt lists and pacman -T
# reports missing is installed through the elevation command, before restowing,
# on every deploy. Real pacman, doas and sudo are never reached.
cat > "$stub_bin/stow" <<'STUB'
#!/usr/bin/env bash
printf 'stow arg=%q\n' "$*" >> "$DOTS_TEST_CALLS"
STUB
cat > "$stub_bin/fake-pacman" <<'STUB'
#!/usr/bin/env bash
if [[ $1 == -T ]]; then
  shift
  [[ -z ${DOTS_TEST_QUERY_RC:-} ]] || exit "$DOTS_TEST_QUERY_RC"
  for dep in "$@"; do
    [[ " ${DOTS_TEST_MISSING:-} " == *" $dep "* ]] && printf '%s\n' "$dep"
  done
  [[ -z ${DOTS_TEST_MISSING:-} ]] || exit 127
  exit 0
fi
printf 'pacman arg=%q\n' "$*" >> "$DOTS_TEST_CALLS"
exit "${DOTS_TEST_PACMAN_RC:-0}"
STUB
cat > "$stub_bin/fake-elevate" <<'STUB'
#!/usr/bin/env bash
printf 'elevate %s\n' "${1##*/}" >> "$DOTS_TEST_CALLS"
exec "$@"
STUB
chmod +x "$stub_bin/stow" "$stub_bin/fake-pacman" "$stub_bin/fake-elevate"
mkdir -p "$fixture_repo/setup/manifests"
printf '# comment line\npython-numpy\n\n  python-pillow  \ngrim\n' \
  > "$fixture_repo/setup/manifests/scripts.txt"
git -C "$fixture_repo" add setup
git -C "$fixture_repo" commit -qm 'script dependencies'
deps_sha=$(git -C "$fixture_repo" rev-parse HEAD)

logged() { cat "$calls" 2>/dev/null || true; }

run_deps() {
  DOTS_PACMAN=fake-pacman DOTS_SUDO=fake-elevate DOTS_INTERACTIVE=${DOTS_TEST_TTY:-1} \
    run_dots "$@"
}

printf '%s\n' "$deps_sha" > "$fixture_state"
rm -f "$calls"
output=$(DOTS_TEST_MISSING='python-pillow grim' run_deps --dry-run)
[[ $output == *'  - install script dependencies: python-pillow grim'* ]] ||
  fail 'dry run did not plan the missing script dependencies'
[[ $output != *'state record only'* ]] || fail 'missing dependencies were reported as no change'
[[ ! -e $calls ]] || fail 'dry run installed script dependencies'

output=$(DOTS_TEST_MISSING='python-pillow grim' run_deps)
[[ $(logged) == $'elevate fake-pacman\npacman arg=-S\\ --needed\\ python-pillow\\ grim' ]] ||
  fail "unexpected install calls: $(logged)"
[[ $output == *'Installing script dependencies: python-pillow grim'* ]] ||
  fail 'install was not announced'

rm -f "$calls"
output=$(run_deps)
[[ ! -e $calls ]] || fail "satisfied dependencies still ran: $(logged)"
[[ $output == *'state record only'* ]] || fail 'satisfied dependencies were planned'

# Deps are checked even when no package changed, and installed before stow.
printf 'three\n' >> "$fixture_repo/alpha/.config/alpha/config"
git -C "$fixture_repo" commit -qam 'alpha again'
rm -f "$calls"
DOTS_TEST_MISSING=grim run_deps >/dev/null
[[ $(logged | head -1) == 'elevate fake-pacman' && $(logged | tail -1) == stow* ]] ||
  fail "dependencies were not installed before restowing: $(logged)"

# Without a terminal nothing can ask for a password: deploy anyway, then fail
# with the command to run.
printf '%s\n' "$deps_sha" > "$fixture_state"
rm -f "$calls"
if output=$(DOTS_TEST_MISSING=grim DOTS_TEST_TTY=0 run_deps 2>&1); then
  fail 'skipped dependencies exited 0'
fi
[[ $output == *'no terminal to ask for a password'* &&
  $output == *'Install them with: sudo pacman -S --needed grim'* ]] ||
  fail 'non-interactive skip was not explained'
grep -q '^stow' "$calls" && ! grep -q '^elevate' "$calls" ||
  fail "non-interactive run should deploy without installing: $(logged)"
[[ $(<"$fixture_state") == "$(git -C "$fixture_repo" rev-parse HEAD)" ]] ||
  fail 'skipped dependencies blocked recording the deploy'

# A refused or failed install still deploys and names what is missing.
printf '%s\n' "$deps_sha" > "$fixture_state"
rm -f "$calls"
if output=$(DOTS_TEST_MISSING=grim DOTS_TEST_PACMAN_RC=1 run_deps 2>&1); then
  fail 'failed dependency install exited 0'
fi
[[ $output == *'script dependencies not installed: grim'* ]] ||
  fail 'failed install did not name the missing dependency'
grep -q '^stow' "$calls" || fail 'failed install stopped the deploy'

# pacman itself failing is not "nothing missing": deploy, then fail.
printf '%s\n' "$deps_sha" > "$fixture_state"
rm -f "$calls"
if output=$(DOTS_TEST_QUERY_RC=1 run_deps 2>&1); then
  fail 'a failed dependency query exited 0'
fi
[[ $output == *'fake-pacman -T failed (exit 1)'* &&
  $output == *'could not check script dependencies'* ]] ||
  fail 'a failed dependency query was not reported'
grep -q '^stow' "$calls" || fail 'a failed dependency query stopped the deploy'

# Without pacman (not Arch) the check is skipped with a notice.
output=$(DOTS_PACMAN=no-such-pacman run_dots --dry-run)
[[ $output == *'no-such-pacman not found; script dependencies were not checked.'* ]] ||
  fail 'missing pacman was not reported'

printf 'ok: dots deploy fixtures\n'
