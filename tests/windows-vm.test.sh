#!/usr/bin/env bash
set -euo pipefail

repo_root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
helper="$repo_root/windows/.local/bin/windows-vm"
compose_file="$repo_root/windows/.local/share/windows-vm/compose.yaml"
test_root=$(mktemp -d -t windows-vm-test.XXXXXX)
trap 'rm -rf -- "$test_root"' EXIT

fail() { printf 'FAIL: %s\n' "$1" >&2; exit 1; }
assert_contains() { grep -Fq -- "$2" "$1" || fail "$1 does not contain [$2]"; }

mkdir -p "$test_root/bin" "$test_root/home" "$test_root/runtime" "$test_root/config"
calls="$test_root/calls"
: > "$calls"

cat > "$test_root/bin/docker" <<'SH'
#!/usr/bin/env bash
printf 'docker %s\n' "$*" >> "$WINDOWS_VM_TEST_CALLS"
if [[ "${WINDOWS_VM_TEST_VALIDATE_COMPOSE:-0}" == 1 && " $* " == *' up --detach windows '* ]]; then
  args=("$@")
  config_args=()
  for arg in "${args[@]}"; do
    if [[ "$arg" == up ]]; then
      config_args+=(config --quiet)
      break
    fi
    config_args+=("$arg")
  done
  exec /usr/bin/docker "${config_args[@]}"
fi
case "${1:-} ${2:-}" in
  'compose version') printf 'Docker Compose version fixture\n' ;;
  'info ') exit 0 ;;
  'ps --all')
    if [[ " $* " == *' --format {{.State}} '* ]]; then
      if [[ -n "${WINDOWS_VM_TEST_PS_STATES+x}" ]]; then
        printf '%b' "$WINDOWS_VM_TEST_PS_STATES"
      elif [[ -r "${WINDOWS_VM_TEST_STATE_FILE:-}" ]]; then
        cat "$WINDOWS_VM_TEST_STATE_FILE"
      else
        printf '%s\n' "${WINDOWS_VM_TEST_CONTAINER_STATUS:-running}"
      fi
      if [[ "${WINDOWS_VM_TEST_PS_EXIT:-0}" != 0 ]]; then
        printf 'daemon unreachable\n' >&2
        exit "$WINDOWS_VM_TEST_PS_EXIT"
      fi
    else
      printf 'fixture-container\n'
    fi
    ;;
  'inspect --format')
    if [[ -r "${WINDOWS_VM_TEST_STATE_FILE:-}" ]]; then
      cat "$WINDOWS_VM_TEST_STATE_FILE"
    else
      printf '%s\n' "${WINDOWS_VM_TEST_CONTAINER_STATUS:-running}"
    fi
    ;;
  'compose --project-name')
    if [[ " $* " == *' up --detach windows '* && -n "${WINDOWS_VM_TEST_STATE_FILE:-}" ]]; then
      printf 'running\n' > "$WINDOWS_VM_TEST_STATE_FILE"
    fi
    case " $* " in
      *' ps -q windows '*) printf 'fixture-container\n' ;;
      *' config --quiet '*) exit 0 ;;
      *) exit 0 ;;
    esac
    ;;
esac
SH
cat > "$test_root/bin/sdl-freerdp3" <<'SH'
#!/usr/bin/env bash
printf 'rdp %s\n' "$*" >> "$WINDOWS_VM_TEST_CALLS"
cat >/dev/null || true
[[ " $* " != *' +auth-only '* ]] || exit 0
exit "${WINDOWS_VM_TEST_RDP_STATUS:-0}"
SH
cat > "$test_root/bin/hyprctl" <<'SH'
#!/usr/bin/env bash
printf '[{"name":"DP-1","focused":true,"scale":%s}]\n' "${WINDOWS_VM_TEST_SCALE:-1}"
SH
cat > "$test_root/bin/notify-send" <<'SH'
#!/usr/bin/env bash
printf 'notify %s\n' "$*" >> "$WINDOWS_VM_TEST_CALLS"
SH
cat > "$test_root/bin/kitty" <<'SH'
#!/usr/bin/env bash
printf 'kitty %s\n' "$*" >> "$WINDOWS_VM_TEST_CALLS"
SH
cat > "$test_root/bin/xdg-open" <<'SH'
#!/usr/bin/env bash
printf 'xdg-open %s\n' "$*" >> "$WINDOWS_VM_TEST_CALLS"
SH
cat > "$test_root/bin/df" <<'SH'
#!/usr/bin/env bash
printf '%s\n' 'Filesystem 1024-blocks Used Available Capacity Mounted on' \
  '/dev/fixture 2147483648 1 2147483647 1% /fixture'
SH
cat > "$test_root/bin/timeout" <<'SH'
#!/usr/bin/env bash
shift
if [[ "${1:-}" == bash ]]; then
  printf 'probe %s\n' "$*" >> "$WINDOWS_VM_TEST_CALLS"
  exit "${WINDOWS_VM_TEST_PORT_STATUS:-1}"
fi
exec "$@"
SH
chmod +x "$test_root/bin/"*

export HOME="$test_root/home"
export PATH="$test_root/bin:/usr/bin"
export WINDOWS_VM_TEST_CALLS="$calls"
export WINDOWS_VM_CONFIG_DIR="$test_root/config"
export WINDOWS_VM_DATA_DIR="$repo_root/windows/.local/share/windows-vm"
export WINDOWS_VM_RUNTIME_DIR="$test_root/runtime"
export WINDOWS_VM_STORAGE_DIR="$test_root/home/.windows"
export WINDOWS_VM_SHARE_DIR="$test_root/home/Windows"

# Before anything is configured the bar polls cheaply: "off" with no docker
# CLI or daemon round trips.
"$helper" status --bar > "$test_root/bar-unconfigured.out"
[[ $(<"$test_root/bar-unconfigured.out") == off ]] || fail 'unconfigured bar status was not off'
grep -q '^docker ' "$calls" && fail 'unconfigured bar status still queried docker'
: > "$calls"

# A configured bar poll is one fresh docker call and a port probe only while
# the container runs. The fixture config makes this work without /dev/kvm.
bar_config="$test_root/bar-config"
mkdir -p "$bar_config"
printf 'WINDOWS_RDP_PORT=3390\n' > "$bar_config/settings.env"
: > "$bar_config/credentials.env"
bar_ps='docker ps --all --format {{.State}} --filter label=com.docker.compose.project=windows-vm --filter label=com.docker.compose.service=windows'
bar_probe='probe bash -c exec 3<>/dev/tcp/127.0.0.1/3390'
bar_status() { # <expected phase> <label>; the fixture is set by the caller
  : > "$calls"
  got=$(WINDOWS_VM_CONFIG_DIR="$bar_config" "$helper" status --bar)
  [[ "$got" == "$1" ]] || fail "bar status for $2 was [$got], expected [$1]"
}
bar_calls() { # <label> <expected calls...>; exact, in order
  local label="$1" expected
  shift
  expected=$(printf '%s\n' "$@")
  [[ "$(<"$calls")" == "$expected" ]] || fail "bar calls for $label were [$(<"$calls")], expected [$expected]"
}

# Every phase: off unless running; ready or starting by the RDP port.
export WINDOWS_VM_TEST_PORT_STATUS=1
for state in created exited paused restarting removing dead; do
  WINDOWS_VM_TEST_CONTAINER_STATUS=$state bar_status off "$state"
  bar_calls "$state" "$bar_ps"
done
WINDOWS_VM_TEST_PS_STATES='' bar_status off 'no container'
bar_calls 'no container' "$bar_ps"
WINDOWS_VM_TEST_CONTAINER_STATUS=running WINDOWS_VM_TEST_PORT_STATUS=1 bar_status starting 'running, RDP closed'
bar_calls 'running, RDP closed' "$bar_ps" "$bar_probe"
WINDOWS_VM_TEST_CONTAINER_STATUS=running WINDOWS_VM_TEST_PORT_STATUS=0 bar_status ready 'running, RDP open'
bar_calls 'running, RDP open' "$bar_ps" "$bar_probe"

# Only the first result counts, whichever way the list is ordered.
WINDOWS_VM_TEST_PS_STATES='exited\nrunning\n' WINDOWS_VM_TEST_PORT_STATUS=0 bar_status off 'first result exited'
bar_calls 'first result exited' "$bar_ps"
WINDOWS_VM_TEST_PS_STATES='running\nexited\n' WINDOWS_VM_TEST_PORT_STATUS=0 bar_status ready 'first result running'
bar_calls 'first result running' "$bar_ps" "$bar_probe"

# A Docker error is "off" with no RDP probe, even if stdout carried a state.
# First prove the fixture really prints the state before it fails.
fixture_out=$(WINDOWS_VM_TEST_PS_EXIT=1 WINDOWS_VM_TEST_PS_STATES='running\n' \
  "$test_root/bin/docker" ps --all --format '{{.State}}' 2>/dev/null || true)
[[ "$fixture_out" == running ]] || fail "error fixture printed [$fixture_out] instead of its requested state"
: > "$calls"
WINDOWS_VM_TEST_PS_EXIT=1 WINDOWS_VM_TEST_PORT_STATUS=0 bar_status off 'docker error'
bar_calls 'docker error' "$bar_ps"
WINDOWS_VM_TEST_PS_EXIT=1 WINDOWS_VM_TEST_PS_STATES='running\n' WINDOWS_VM_TEST_PORT_STATUS=0 bar_status off 'docker error with output'
bar_calls 'docker error with output' "$bar_ps"

# No docker binary at all: off, with nothing to call. This PATH leaves out
# /usr/bin, where the real docker lives, and links only what the bar path
# needs to start the helper.
mkdir -p "$test_root/bin-nodocker"
for tool in bash realpath sed tail; do
  ln -s "$(command -v "$tool")" "$test_root/bin-nodocker/$tool"
done
[[ ! -e "$test_root/bin-nodocker/docker" ]] || fail 'no-docker PATH contains docker'
: > "$calls"
got=$(PATH="$test_root/bin-nodocker" WINDOWS_VM_CONFIG_DIR="$bar_config" "$helper" status --bar)
[[ "$got" == off && ! -s "$calls" ]] || fail "bar status without docker was [$got] with calls [$(<"$calls")]"

# One container going through its life: each poll is fresh, never cached.
state_file="$test_root/bar-life"
export WINDOWS_VM_TEST_STATE_FILE="$state_file"
sequence=('created off 1' 'running starting 1' 'running starting 1' 'running ready 0' 'running starting 1'
  'paused off 0' 'running ready 0' 'exited off 0')
for step in "${sequence[@]}"; do
  read -r state phase port_status <<< "$step"
  printf '%s\n' "$state" > "$state_file"
  WINDOWS_VM_TEST_PORT_STATUS=$port_status bar_status "$phase" "life $state/$port_status"
  if [[ "$state" == running ]]; then
    bar_calls "life $state" "$bar_ps" "$bar_probe"
  else
    bar_calls "life $state" "$bar_ps"
  fi
done
unset WINDOWS_VM_TEST_STATE_FILE

# Full diagnostics keep their own checks: compose, daemon, id, inspect.
: > "$calls"
WINDOWS_VM_TEST_CONTAINER_STATUS=running WINDOWS_VM_TEST_PORT_STATUS=0 \
  WINDOWS_VM_CONFIG_DIR="$bar_config" "$helper" status > "$test_root/status-full.out"
assert_contains "$test_root/status-full.out" 'Container:     running'
assert_contains "$test_root/status-full.out" 'RDP:           ready (127.0.0.1:3390)'
bar_calls 'full status' 'docker compose version' 'docker info' \
  'docker ps --all --quiet --filter label=com.docker.compose.project=windows-vm --filter label=com.docker.compose.service=windows' \
  'docker inspect --format {{.State.Status}} fixture-container' "$bar_probe"
unset WINDOWS_VM_TEST_PORT_STATUS
: > "$calls"
export WINDOWS_VM_NONINTERACTIVE=1
export WINDOWS_VM_INSTALL_PASSWORD="fixture 'secret'"

# A missing setup routes the main entry point to the configured terminal.
WINDOWS_VM_DRY_RUN=1 "$helper" launch > "$test_root/missing.out" 2>&1
assert_contains "$test_root/missing.out" 'kitty'
[[ ! -e "$WINDOWS_VM_CONFIG_DIR/settings.env" ]] || fail 'dry-run launch wrote configuration'

# Install dry-run is side-effect free and reports all managed paths. The real
# dependency gate (KVM, /dev/net/tun) runs before the dry-run branch, so on
# hosts without virtualization devices this check is skipped entirely.
if [[ -c /dev/kvm && -r /dev/kvm && -w /dev/kvm && -c /dev/net/tun ]]; then
WINDOWS_VM_DRY_RUN=1 "$helper" install > "$test_root/install-dry.out" 2>&1
assert_contains "$test_root/install-dry.out" "$WINDOWS_VM_STORAGE_DIR"
[[ ! -e "$WINDOWS_VM_CONFIG_DIR/settings.env" ]] || fail 'install dry-run wrote settings'
fi

# A fixture install writes only under the temporary HOME and starts fake Docker.
# check_install_prerequisites requires /dev/kvm and /dev/net/tun, which do not
# exist in containers or VMs without nested virtualization, so the fixture
# install section is skipped there. The dry-run checks above stay active.
if [[ -c /dev/kvm && -r /dev/kvm && -w /dev/kvm && -c /dev/net/tun ]]; then
WINDOWS_VM_TEST_VALIDATE_COMPOSE=1 "$helper" install > "$test_root/install.out" 2>&1
[[ -d "$WINDOWS_VM_STORAGE_DIR" && -d "$WINDOWS_VM_SHARE_DIR" ]] || fail 'install did not create managed directories'
[[ $(stat -c %a "$WINDOWS_VM_CONFIG_DIR/settings.env") == 600 ]] || fail 'settings are not mode 0600'
[[ $(stat -c %a "$WINDOWS_VM_CONFIG_DIR/credentials.env") == 600 ]] || fail 'credentials are not mode 0600'
grep -Fq 'WINDOWS_PASSWORD_B64=' "$WINDOWS_VM_CONFIG_DIR/credentials.env" || fail 'password was not encoded'
grep -Fq "fixture 'secret'" "$WINDOWS_VM_CONFIG_DIR/credentials.env" && fail 'plaintext password was written'
fixture_digest="dockurr/windows@sha256:$(printf 'b%.0s' {1..64})"
sed -i "s|^WINDOWS_IMAGE=.*|WINDOWS_IMAGE=$fixture_digest|" "$WINDOWS_VM_CONFIG_DIR/settings.env"
printf 'WINDOWS_START_TIMEOUT=1\n' >> "$WINDOWS_VM_CONFIG_DIR/settings.env"
export WINDOWS_VM_TEST_PORT_STATUS=0

# Compose must expose only localhost and only the intended host paths.
runtime_env="$test_root/container.env"
printf 'USERNAME=liam\nPASSWORD=fixture\n' > "$runtime_env"
WINDOWS_VM_CONTAINER_ENV="$runtime_env" docker compose \
  --env-file "$WINDOWS_VM_CONFIG_DIR/settings.env" -f "$compose_file" config --quiet
assert_contains "$compose_file" '127.0.0.1:${WINDOWS_WEB_PORT:-8006}:8006/tcp'
assert_contains "$compose_file" '127.0.0.1:${WINDOWS_RDP_PORT:-3389}:3389/tcp'
assert_contains "$compose_file" '${WINDOWS_SHARE_DIR:?windows-vm must provide its shared directory}:/shared'
assert_contains "$compose_file" '${WINDOWS_OEM_DIR:-./oem}:/oem:ro'
assert_contains "$WINDOWS_VM_CONFIG_DIR/settings.env" "WINDOWS_OEM_DIR=$WINDOWS_VM_DATA_DIR/oem"
assert_contains "$repo_root/windows/.local/share/windows-vm/oem/install.ps1" 'Microsoft.Sysinternals'
assert_contains "$repo_root/windows/.local/share/windows-vm/oem/install.ps1" 'voidtools.Everything'
assert_contains "$repo_root/windows/.local/share/windows-vm/oem/install.ps1" 'ImputNet.Helium'
assert_contains "$repo_root/windows/.local/share/windows-vm/oem/install.ps1" 'PuTTY.PuTTY'

# Status is concise and includes the security-sensitive paths and endpoints.
"$helper" status > "$test_root/status.out"
assert_contains "$test_root/status.out" 'Installed:     yes'
assert_contains "$test_root/status.out" 'KVM:'
assert_contains "$test_root/status.out" "$WINDOWS_VM_SHARE_DIR"
assert_contains "$test_root/status.out" '127.0.0.1:3389'

# Scale mapping uses only values FreeRDP supports.
for pair in '1 100' '1.4 140' '1.8 180'; do
  set -- $pair
  WINDOWS_VM_TEST_SCALE="$1" WINDOWS_VM_DRY_RUN=1 "$helper" status >/dev/null
  scale=$(WINDOWS_VM_TEST_SCALE="$1" bash -c \
    'source "$1" help >/dev/null; focused_scale' _ "$helper")
  [[ "$scale" == "$2" ]] || fail "scale $1 mapped to $scale instead of $2"
done

# Starting a stopped VM and a clean RDP exit both emit lifecycle notifications.
: > "$calls"
export WINDOWS_VM_TEST_STATE_FILE="$test_root/container-state"
printf 'stopped\n' > "$WINDOWS_VM_TEST_STATE_FILE"
WINDOWS_VM_TEST_SCALE=1.4 "$helper" launch > "$test_root/launch.out" 2>&1
assert_contains "$calls" '+dynamic-resolution +f /clipboard /sound /microphone'
assert_contains "$calls" '/scale:140'
assert_contains "$calls" ' stop windows'
assert_contains "$calls" 'Windows VM started'
assert_contains "$calls" 'Windows VM stopped'

# The explicit stop command also notifies only after Docker succeeds.
: > "$calls"
"$helper" stop > "$test_root/stop.out" 2>&1
assert_contains "$calls" ' stop windows'
assert_contains "$calls" 'Windows VM stopped'

# Keep-alive and client failure both preserve the running VM.
: > "$calls"
"$helper" launch --keep-alive > "$test_root/keep.out" 2>&1
grep -Fq ' stop windows' "$calls" && fail 'keep-alive stopped the VM'
: > "$calls"
set +e
WINDOWS_VM_TEST_RDP_STATUS=7 "$helper" launch > "$test_root/failed-rdp.out" 2>&1
rdp_status=$?
set -e
[[ "$rdp_status" == 7 ]] || fail "failed RDP returned $rdp_status instead of 7"
grep -Fq ' stop windows' "$calls" && fail 'failed RDP stopped the VM'
assert_contains "$test_root/failed-rdp.out" 'left running for troubleshooting'

# A configured launch dry-run plans the remaining steps without touching Docker
# state or RDP. ensure_runtime_dir is a no-op under --dry-run, so point the
# runtime directory at a path that does not exist: the unfixed script opened
# its lock there and died with ENOENT, and a dry-run must not create it either.
dry_runtime="$test_root/dry-runtime"
: > "$calls"
printf 'stopped\n' > "$WINDOWS_VM_TEST_STATE_FILE"
set +e
WINDOWS_VM_DRY_RUN=1 WINDOWS_VM_RUNTIME_DIR="$dry_runtime" \
  "$helper" launch > "$test_root/launch-dry.out" 2>&1
launch_dry_status=$?
set -e
[[ "$launch_dry_status" == 0 ]] || fail "launch dry-run exited $launch_dry_status"
[[ ! -e "$dry_runtime" ]] || fail 'launch dry-run created the runtime directory'
assert_contains "$test_root/launch-dry.out" "dry-run: lock $dry_runtime/launch.lock"
assert_contains "$test_root/launch-dry.out" 'dry-run: docker compose up --detach windows'
assert_contains "$test_root/launch-dry.out" 'dry-run: connect sdl-freerdp3 as '
assert_contains "$test_root/launch-dry.out" 'dry-run: docker compose stop windows'
grep -Fq ' up --detach windows' "$calls" && fail 'launch dry-run started the VM'
grep -Fq ' stop windows' "$calls" && fail 'launch dry-run stopped the VM'
grep -q '^rdp ' "$calls" && fail 'launch dry-run invoked the RDP client'
[[ $(<"$WINDOWS_VM_TEST_STATE_FILE") == stopped ]] || fail 'launch dry-run changed container state'

# The plan mirrors the real path: an already running VM is not started again.
printf 'running\n' > "$WINDOWS_VM_TEST_STATE_FILE"
WINDOWS_VM_DRY_RUN=1 "$helper" launch > "$test_root/launch-dry-running.out" 2>&1
grep -Fq 'dry-run: docker compose up --detach windows' "$test_root/launch-dry-running.out" \
  && fail 'dry-run planned to start a running VM'
assert_contains "$test_root/launch-dry-running.out" 'dry-run: docker compose stop windows'

# Keep-alive suppresses only the post-session stop in the planned output.
WINDOWS_VM_DRY_RUN=1 "$helper" launch --keep-alive > "$test_root/launch-dry-keep.out" 2>&1
assert_contains "$test_root/launch-dry-keep.out" 'dry-run: connect sdl-freerdp3 as '
grep -Fq 'dry-run: docker compose stop windows' "$test_root/launch-dry-keep.out" \
  && fail 'keep-alive dry-run planned a stop'

# Non-destructive removal preserves all three user directories.
WINDOWS_VM_DRY_RUN=1 "$helper" remove > "$test_root/remove.out"
assert_contains "$test_root/remove.out" "$WINDOWS_VM_STORAGE_DIR"
[[ -d "$WINDOWS_VM_STORAGE_DIR" && -d "$WINDOWS_VM_SHARE_DIR" ]] || fail 'remove dry-run deleted user data'

# The real launch implementation carries the required RDP channels and lifecycle guard.
assert_contains "$helper" '/from-stdin:force'
assert_contains "$helper" '+dynamic-resolution +f'
assert_contains "$helper" '/clipboard /sound /microphone'
[[ $(grep -Fc '/cert:ignore' "$helper") == 2 ]] || fail 'RDP certificate handling is not consistently non-interactive'
grep -Fq '/cert:tofu' "$helper" && fail 'interactive TOFU certificate handling is still enabled'
assert_contains "$helper" 'if (( rdp_status != 0 ))'
assert_contains "$helper" 'compose stop windows'
assert_contains "$helper" 'flock -n 9'

set +e
"$helper" launch --unknown >/dev/null 2>&1
unknown_status=$?
set -e
[[ "$unknown_status" == 2 ]] || fail 'unknown launch option was accepted'

assert_contains "$repo_root/hypr/.config/hypr/conf/keybindings.lua" \
  'exec(mod .. " + ALT + W", "Windows VM", "$HOME/.local/bin/windows-vm launch")'
assert_contains "$repo_root/hypr/.config/hypr/conf/keybindings.lua" \
  'exec(mod .. " + CTRL + ALT + W", "stop Windows VM", "$HOME/.local/bin/windows-vm stop")'

# Purge requires exact confirmation, deletes only managed defaults, and keeps Shared.
default_config="$HOME/.config/windows"
mkdir -p "$default_config"
cp "$WINDOWS_VM_CONFIG_DIR/settings.env" "$default_config/settings.env"
cp "$WINDOWS_VM_CONFIG_DIR/credentials.env" "$default_config/credentials.env"
set +e
printf 'no\n' | env -u WINDOWS_VM_CONFIG_DIR -u WINDOWS_VM_STORAGE_DIR \
  -u WINDOWS_VM_SHARE_DIR "$helper" remove --purge-data >/dev/null 2>&1
cancel_status=$?
set -e
[[ "$cancel_status" == 1 && -d "$HOME/.windows" ]] || fail 'cancelled purge removed VM data'
printf '%s\n' "$HOME/.windows" | env -u WINDOWS_VM_CONFIG_DIR \
  -u WINDOWS_VM_STORAGE_DIR -u WINDOWS_VM_SHARE_DIR \
  "$helper" remove --purge-data >/dev/null 2>&1
[[ ! -e "$HOME/.windows" && ! -e "$default_config" ]] || fail 'confirmed purge kept managed VM data'
[[ -d "$HOME/Windows" ]] || fail 'confirmed purge deleted the shared folder'
fi

printf 'ok: windows-vm fixtures\n'
