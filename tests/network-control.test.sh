#!/usr/bin/env bash
set -euo pipefail

repo_root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
backend="$repo_root/hypr/.config/hypr/scripts/network-control"
panel="$repo_root/quickshell/.config/quickshell/NetworkPanel.qml"
state="$repo_root/quickshell/.config/quickshell/NetworkState.qml"
test_root=$(mktemp -d -t network-control-test.XXXXXX)
trap 'rm -rf -- "$test_root"' EXIT

fail() { printf 'FAIL: %s\n' "$1" >&2; exit 1; }
assert() { "$@" || fail "$*"; }

require_jq() {
  command -v jq >/dev/null 2>&1 || {
    printf 'skip: jq is not installed\n'
    exit 0
  }
}

require_jq
mkdir -p "$test_root/bin" "$test_root/runtime"

cat > "$test_root/bin/nmcli" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$NMCLI_CALLS"
case "$*" in
  '-t -f WIFI general status') printf 'enabled\n' ;;
  '-t -f DEVICE,TYPE,STATE device status')
    if [[ ${NMCLI_WIRED_FIRST:-} == 1 ]]; then
      printf 'enp1s0:ethernet:connected\nwlp2s0:wifi:connected\n'
    else
      printf 'wlp2s0:wifi:connected\nenp1s0:ethernet:disconnected\n'
    fi
    ;;
  '-t -f DEVICE,TYPE device status') printf 'wlp2s0:wifi\nenp1s0:ethernet\n' ;;
  '-g GENERAL.CONNECTION device show wlp2s0') printf 'Cafe;Net\n' ;;
  '-t -f IN-USE,SIGNAL,SSID device wifi list ifname wlp2s0 --rescan no') printf '*:71:Cafe;Net\n' ;;
  'device wifi rescan ifname wlp2s0') : ;;
  '-t -f BSSID,SSID,SIGNAL,SECURITY device wifi list ifname wlp2s0 --rescan no') printf 'AA:BB:CC:DD:EE:FF:Open Cafe:84:--\n11:22:33:44:55:66:Secure Cafe:62:WPA2\n' ;;
  '-g 802-11-wireless.ssid connection show id Cafe;Net') printf 'Cafe;Net\n' ;;
  '-g 802-11-wireless-security.key-mgmt connection show id Cafe;Net') printf 'wpa-psk\n' ;;
  '--ask --show-secrets --get-values 802-11-wireless-security.psk connection show id Cafe;Net')
    if [[ ${NMCLI_DENY_SECRETS:-} == 1 ]]; then
      printf 'Error: NetworkManager authorization denied\n' >&2
      exit 1
    fi
    printf 'fixture:secret;\\value\n'
    ;;
  *) : ;;
esac
SH
chmod +x "$test_root/bin/nmcli"

cat > "$test_root/bin/qrencode" <<'SH'
#!/usr/bin/env bash
while (($#)); do
  if [[ $1 == -o ]]; then output=$2; shift 2; continue; fi
  shift
done
cat > "$output"
SH
chmod +x "$test_root/bin/qrencode"

export NMCLI_CALLS="$test_root/nmcli.calls"
run() { NMCLI="$test_root/bin/nmcli" QRENCODE="$test_root/bin/qrencode" XDG_RUNTIME_DIR="$test_root/runtime" "$backend" "$@"; }

# Status runs against a model of NetworkManager (tests/fixtures/network-control)
# so each case states its devices and properties instead of scripting argv.
model_stub="$repo_root/tests/fixtures/network-control/nmcli-model"
model_dir="$test_root/model"
export NM_CALLS="$test_root/model.calls"
mkdir -p "$model_dir"

# model_wifi [profile]: wifi up on wlp2s0 with two addresses and three DNS
# servers, ethernet present but down.
model_wifi() {
  rm -f "${model_dir:?}"/*
  printf 'wlp2s0:wifi:connected\nenp1s0:ethernet:disconnected\n' > "$model_dir/devices"
  printf 'GENERAL.TYPE\twifi\nGENERAL.CONNECTION\t%s\nIP4.ADDRESS[1]\t192.0.2.22/24\nIP4.ADDRESS[2]\t198.51.100.7/25\nIP4.GATEWAY\t192.0.2.1\nIP4.DNS[1]\t1.1.1.1\nIP4.DNS[2]\t1.0.0.1\nIP4.DNS[3]\t9.9.9.9\n' "${1:-Cafe;Net}" > "$model_dir/wlp2s0.props"
  printf '*:71:%s\n :40:Other\n' "${2:-Cafe;Net}" > "$model_dir/wlp2s0.aps"
  printf 'GENERAL.TYPE\tethernet\nGENERAL.CONNECTION\t--\n' > "$model_dir/enp1s0.props"
}
model_run() { NMCLI="$model_stub" NM_MODEL_DIR="$model_dir" XDG_RUNTIME_DIR="$test_root/runtime" "$backend" status; }
nm_calls() { wc -l < "$NM_CALLS"; }

# Read-only panel status deliberately exposes addresses and DNS, never a PSK.
model_wifi
: > "$NM_CALLS"
status=$(model_run)
jq -e '.wifiEnabled and .connectionType == "wifi" and .interface == "wlp2s0" and .connectionState == "connected" and .profile == "Cafe;Net" and .ssid == "Cafe;Net" and .signal == 71 and .ipv4 == "192.0.2.22" and .gateway == "192.0.2.1" and .dns == ["1.1.1.1", "1.0.0.1", "9.9.9.9"] and .ipv4Method == "auto"' <<<"$status" >/dev/null || fail 'status JSON omitted active connection information'
! grep -Fq 'fixture:secret' <<<"$status" || fail 'status leaked a Wi-Fi secret'
# One read of the device, not one per property: general status, device status,
# one device show, the profile's ipv4.method and the Wi-Fi list.
[[ $(nm_calls) == 5 ]] || fail "status made $(nm_calls) nmcli calls, expected 5"
[[ $(grep -c '^-t .*device show' "$NM_CALLS") == 1 ]] || fail 'status read the device more than once'
! grep -Eq -- '^-g .* device show' "$NM_CALLS" || fail 'status fell back to a per-property device read'

# Property order is NetworkManager's business, not the panel's.
NM_SHUFFLE=1 model_run | jq -e --argjson want "$status" '. == $want' >/dev/null \
  || fail 'status changed when nmcli listed device properties in another order'

# NetworkManager before 1.10 names the type 802-11-wireless / 802-3-ethernet.
sed -i 's/^GENERAL.TYPE\twifi/GENERAL.TYPE\t802-11-wireless/' "$model_dir/wlp2s0.props"
model_run | jq -e '.connectionType == "wifi"' >/dev/null \
  || fail 'status did not normalize a legacy 802-11-wireless device type'
model_wifi

# Profile names keep their colons and backslashes whether or not nmcli would
# escape them in this output mode: the panel asks for raw values.
model_wifi 'Lab:Net\2' 'Lab:Net\2'
for escaped in 0 1; do
  NM_ESCAPE_MULTILINE=$escaped model_run | jq -e '.profile == "Lab:Net\\2"' >/dev/null \
    || fail "status mangled a profile name with a colon and backslash (escape=$escaped)"
done
model_wifi

# A wired link: no Wi-Fi list read, no SSID, device order decides when both are up.
rm -f "${model_dir:?}"/*
printf 'enp1s0:ethernet:connected\nwlp2s0:wifi:connected\n' > "$model_dir/devices"
printf 'GENERAL.TYPE\t802-3-ethernet\nGENERAL.CONNECTION\tWired connection 1\nIP4.ADDRESS[1]\t203.0.113.9/24\nIP4.GATEWAY\t203.0.113.1\nIP4.DNS[1]\t203.0.113.1\n' > "$model_dir/enp1s0.props"
printf 'GENERAL.TYPE\twifi\nGENERAL.CONNECTION\tCafe\nIP4.ADDRESS[1]\t192.0.2.22/24\n' > "$model_dir/wlp2s0.props"
: > "$NM_CALLS"
model_run | jq -e '.connectionType == "ethernet" and .interface == "enp1s0" and .profile == "Wired connection 1" and .ssid == "" and .signal == 0 and .ipv4 == "203.0.113.9" and .dns == ["203.0.113.1"]' >/dev/null \
  || fail 'status did not describe the wired link that sorts first'
! grep -Fq 'wifi list' "$NM_CALLS" || fail 'a wired status read the Wi-Fi list'
[[ $(nm_calls) == 4 ]] || fail "wired status made $(nm_calls) nmcli calls, expected 4"

# A connected device with no saved profile, gateway or DNS reports empty fields.
printf 'GENERAL.TYPE\tethernet\nGENERAL.CONNECTION\t--\nIP4.GATEWAY\t\n' > "$model_dir/enp1s0.props"
: > "$NM_CALLS"
model_run | jq -e '.connectionState == "connected" and .profile == "" and .ipv4Method == "" and .gateway == "" and .ipv4 == "" and .dns == []' >/dev/null \
  || fail 'status did not report empty fields for a profile-less device'
! grep -Fq 'connection show' "$NM_CALLS" || fail 'status read a profile that does not exist'

# Nothing connected: valid JSON, and no `device show` for an empty interface.
model_wifi
printf 'wlp2s0:wifi:disconnected\nenp1s0:ethernet:unavailable\n' > "$model_dir/devices"
: > "$NM_CALLS"
model_run | jq -e '.wifiEnabled and .connectionState == "disconnected" and .connectionType == "none" and .interface == "" and .profile == "" and .signal == 0 and .dns == [] and .ipv4Method == ""' >/dev/null \
  || fail 'a disconnected status was not valid disconnected JSON'
! grep -Fq 'device show' "$NM_CALLS" || fail 'a disconnected status read a device it does not have'
[[ $(nm_calls) == 2 ]] || fail "disconnected status made $(nm_calls) nmcli calls, expected 2"
NM_WIFI=disabled model_run | jq -e '.wifiEnabled == false and .connectionState == "disconnected"' >/dev/null \
  || fail 'status ignored a disabled Wi-Fi radio'

# The device vanishes between the two reads (nmcli exit 10): report
# disconnected, then recover.
model_wifi
: > "$NM_CALLS"
NM_FAIL_SHOW=wlp2s0 model_run | jq -e '.connectionState == "disconnected" and .interface == "" and .dns == []' >/dev/null \
  || fail 'status failed when the device vanished between reads'
touch "$test_root/vanish-once"
NM_FAIL_SHOW_ONCE="$test_root/vanish-once" model_run | jq -e '.connectionState == "disconnected"' >/dev/null \
  || fail 'status failed on a device that vanished once'
model_run | jq -e '.connectionState == "connected" and .profile == "Cafe;Net"' >/dev/null \
  || fail 'status did not recover once the device came back'

# NetworkManager not answering is an error the panel reports, never a disconnect
# or any JSON: at the first read, after the inventory read, or after it has
# listed a device and then stops answering the device read.
expect_unavailable() {
  local label=$1 out=$test_root/down.out err=$test_root/down.err
  shift
  if (declare -x "$@"; model_run) >"$out" 2>"$err"; then
    fail "status exited 0 when NetworkManager went away ($label)"
  fi
  grep -Fq 'NetworkManager is unavailable' "$err" || fail "status did not say NetworkManager is unavailable ($label)"
  [[ ! -s $out ]] || fail "status printed output when NetworkManager went away ($label)"
}
model_wifi
expect_unavailable 'first read' NM_FAIL_ALL=1
expect_unavailable 'inventory read' NM_FAIL_INVENTORY=1
expect_unavailable 'device read' NM_FAIL_SHOW=wlp2s0 NM_FAIL_SHOW_CODE=8
# A service that is gone for one refresh recovers on the next, in either place.
touch "$test_root/inventory-once"
NM_FAIL_INVENTORY_ONCE="$test_root/inventory-once" model_run >/dev/null 2>&1 && fail 'status survived a lost inventory read'
model_run | jq -e '.connectionState == "connected" and .profile == "Cafe;Net"' >/dev/null \
  || fail 'status did not recover after a lost inventory read'
touch "$test_root/show-once"
NM_FAIL_SHOW_ONCE="$test_root/show-once" NM_FAIL_SHOW_CODE=8 model_run >/dev/null 2>&1 && fail 'status survived a lost device read'
model_run | jq -e '.connectionState == "connected" and .profile == "Cafe;Net"' >/dev/null \
  || fail 'status did not recover after a lost device read'
# A successful inventory with nothing connected is a normal disconnect, and
# makes no device read.
printf 'wlp2s0:wifi:disconnected\n' > "$model_dir/devices"
: > "$NM_CALLS"
model_run | jq -e '.connectionState == "disconnected" and .wifiEnabled == true' >/dev/null \
  || fail 'an empty-but-successful inventory was not a normal disconnect'
! grep -Fq 'device show' "$NM_CALLS" || fail 'a normal disconnect read a device'
model_wifi

scan=$(run scan)
jq -e 'length == 2 and .[0].ssid == "Open Cafe" and .[0].security == "--" and .[1].security == "WPA2"' <<<"$scan" >/dev/null || fail 'scan JSON did not preserve connection options'

: > "$NMCLI_CALLS"
run --dry-run dns custom '1.1.1.1 1.0.0.1' >/dev/null
run --dry-run ipv4 manual 192.0.2.44 24 192.0.2.1 '9.9.9.9' >/dev/null
! grep -E '^(connection modify|connection up|radio wifi|device disconnect|device wifi connect)' "$NMCLI_CALLS" \
  || fail 'dry-run made a NetworkManager mutation'

if run --dry-run ipv4 manual not-an-ip 24 192.0.2.1 '' >/dev/null 2>&1; then
  fail 'manual IPv4 accepted an invalid address'
fi
if run --dry-run ipv4 manual 192.0.2.44 33 192.0.2.1 '' >/dev/null 2>&1; then
  fail 'manual IPv4 accepted an invalid prefix'
fi
if run --dry-run dns custom bad.ip >/dev/null 2>&1; then
  fail 'DNS accepted an invalid address'
fi
if run --dry-run dns custom '1.1.1.1 1.0.0.1 9.9.9.9 8.8.8.8 8.8.4.4' >/dev/null 2>&1; then
  fail 'DNS accepted more than four servers'
fi
if run --dry-run dns custom '   ' >/dev/null 2>&1; then
  fail 'DNS accepted a blank server list'
fi
if run --dry-run ipv4 manual 192.0.2.44 24 192.0.2.1 '1.1.1.1 1.0.0.1 9.9.9.9 8.8.8.8 8.8.4.4' >/dev/null 2>&1; then
  fail 'manual IPv4 accepted more than four DNS servers'
fi
# Validate the entire argument, including later lines, before passing it to nmcli.
for values in $'1.1.1.1\nbad.ip' $'1.1.1.1\n1.0.0.1 9.9.9.9 8.8.8.8 8.8.4.4'; do
  if run --dry-run dns custom "$values" >/dev/null 2>&1; then
    fail 'custom DNS skipped validation after a newline'
  fi
  if run --dry-run ipv4 manual 192.0.2.44 24 192.0.2.1 "$values" >/dev/null 2>&1; then
    fail 'manual IPv4 skipped DNS validation after a newline'
  fi
done
# A glob must be validated as text, never expanded against the working directory.
if (cd "$test_root/runtime" && touch 1.1.1.1 && run --dry-run dns custom '*') >/dev/null 2>&1; then
  fail 'DNS expanded a glob into a server list'
fi

# Four servers are written to the saved profile (no --temporary), which
# NetworkManager keeps on disk across reboots, then the profile is re-applied.
: > "$NMCLI_CALLS"
run dns custom '1.1.1.1 1.0.0.1 9.9.9.9 8.8.8.8' >/dev/null
grep -Fqx 'connection modify Cafe;Net ipv4.dns 1.1.1.1 1.0.0.1 9.9.9.9 8.8.8.8 ipv4.ignore-auto-dns yes' "$NMCLI_CALLS" \
  || fail 'four DNS servers were not saved to the connection profile'
grep -Fqx 'connection up Cafe;Net' "$NMCLI_CALLS" || fail 'saved DNS was not re-applied to the connection'
! grep -Fq -- '--temporary' "$NMCLI_CALLS" || fail 'DNS change would not persist across reboots'
: > "$NMCLI_CALLS"
run ipv4 manual 192.0.2.44 24 192.0.2.1 '1.1.1.1 1.0.0.1 9.9.9.9 8.8.8.8' >/dev/null
grep -Fqx 'connection modify Cafe;Net ipv4.method manual ipv4.addresses 192.0.2.44/24 ipv4.gateway 192.0.2.1 ipv4.dns 1.1.1.1 1.0.0.1 9.9.9.9 8.8.8.8 ipv4.ignore-auto-dns yes' "$NMCLI_CALLS" \
  || fail 'manual IPv4 did not save four DNS servers to the profile'

qr_json=$(run qr)
jq -e '.ssid == "Cafe;Net" and .security == "WPA" and (.path | endswith("/wifi.svg"))' <<<"$qr_json" >/dev/null || fail 'QR output did not limit itself to metadata'
! grep -Fq 'fixture:secret' <<<"$qr_json" || fail 'QR JSON leaked a Wi-Fi secret'
qr_file=$(jq -r .path <<<"$qr_json")
[[ $(stat -c '%a' "$qr_file") == 600 ]] || fail 'QR SVG is not owner-readable only'
grep -Fq 'WIFI:T:WPA;S:Cafe\;Net;P:fixture\:secret\;\\value;;' "$qr_file" || fail 'QR payload is not standards escaped'
! grep -Fq 'fixture:secret' "$NMCLI_CALLS" || fail 'Wi-Fi secret was passed to NetworkManager as an argument'
grep -Fqx -- '--ask --show-secrets --get-values 802-11-wireless-security.psk connection show id Cafe;Net' "$NMCLI_CALLS" \
  || fail 'QR secret read did not enable NetworkManager authorization'
if NMCLI_DENY_SECRETS=1 run qr >"$test_root/denied.out" 2>"$test_root/denied.err"; then
  fail 'QR generation ignored denied NetworkManager authorization'
fi
grep -Fq 'authorization was cancelled or denied' "$test_root/denied.err" \
  || fail 'QR authorization failure did not provide an actionable error'
! grep -Fq 'fixture:secret' "$test_root/denied.out" "$test_root/denied.err" \
  || fail 'QR authorization failure leaked a Wi-Fi secret'
NMCLI_LEGACY_TYPES=1 run qr >"$test_root/legacy-qr.json" 2>&1 \
  || fail 'QR refused a legacy 802-11-wireless device type'
jq -e '.ssid == "Cafe;Net"' "$test_root/legacy-qr.json" >/dev/null \
  || fail 'QR metadata changed on a legacy 802-11-wireless device type'
NMCLI_WIRED_FIRST=1 run qr >"$test_root/wired-first-qr.json" 2>&1 \
  || fail 'QR followed the wired link instead of the connected Wi-Fi device'
jq -e '.ssid == "Cafe;Net"' "$test_root/wired-first-qr.json" >/dev/null \
  || fail 'QR shared the wrong network while a wired link was also up'

# Kept as a text check for Wi-Fi secrets: the panel and state must not hold a
# password input, write resolv.conf raw, escalate, or build a shell command from
# UI text. They must also stay theme-driven.
! sed '/^[[:space:]]*\/\//d' "$panel" "$state" | grep -nE '"#[0-9a-fA-F]{3,8}"|resolv\.conf|password|pkexec|sudo|sh", "-c' \
  || fail 'panel bypasses theme or credential boundaries'

if command -v quickshell >/dev/null 2>&1; then
  smoke_log="$test_root/network-smoke.log"
  QT_QPA_PLATFORM=offscreen NETWORK_CONTROL="$backend" NMCLI="$test_root/bin/nmcli" \
    timeout 30 quickshell -p "$repo_root/quickshell/.config/quickshell/NetworkSmoke.qml" >"$smoke_log" 2>&1 || true
  grep -Fq 'ok: NetworkState logic' "$smoke_log" \
    || { sed -n '1,120p' "$smoke_log" >&2; fail 'NetworkSmoke.qml did not parse and run'; }
  ! grep -Fq 'FAIL' "$smoke_log" || fail 'NetworkSmoke.qml reported a failing assertion'
  speed_smoke_log="$test_root/speed-test-smoke.log"
  QT_QPA_PLATFORM=offscreen timeout 30 quickshell -p "$repo_root/quickshell/.config/quickshell/SpeedTestSmoke.qml" >"$speed_smoke_log" 2>&1 || true
  grep -Fq 'ok: Speed test logic' "$speed_smoke_log" \
    || { sed -n '1,120p' "$speed_smoke_log" >&2; fail 'SpeedTestSmoke.qml did not parse and run'; }
  ! grep -Fq 'FAIL' "$speed_smoke_log" || fail 'SpeedTestSmoke.qml reported a failing assertion'
fi

printf 'ok: network-control fixtures\n'
