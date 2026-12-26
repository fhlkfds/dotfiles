#!/usr/bin/env bash
# Super+K refresh: KeybindsState must not rebuild rows from collector output
# that is byte-identical to what the current rows came from, and must still
# rebuild after a fallback, a direct write, or any change in the bytes.
#
# Runs the real quickshell/.config/quickshell/KeybindsState.qml under Qt's own
# `qml` with stand-in Quickshell modules (tests/fixtures/qml-fake-quickshell),
# because the two Processes need completions in an order the test picks.
#
# KEYBINDS_STATE_QML  KeybindsState.qml to test (default: the repository's)
# KEYBINDS_REFRESH_QML  qml binary (default: qml, then /usr/lib/qt6/bin/qml)
# A private Qt works through the usual LD_LIBRARY_PATH, QT_PLUGIN_PATH and
# QML_IMPORT_PATH; the fake modules are added in front of QML_IMPORT_PATH.
set -euo pipefail

repo_root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
state_qml=${KEYBINDS_STATE_QML:-$repo_root/quickshell/.config/quickshell/KeybindsState.qml}
fixtures="$repo_root/tests/fixtures"

fail() {
  printf 'FAIL: %s\n' "$1" >&2
  exit 1
}

test -f "$state_qml" || fail "missing KeybindsState.qml: $state_qml"
bash -n "${BASH_SOURCE[0]}"

qml_bin=${KEYBINDS_REFRESH_QML:-}
if [[ -z $qml_bin ]]; then
  if command -v qml >/dev/null 2>&1; then
    qml_bin=qml
  elif [[ -x /usr/lib/qt6/bin/qml ]]; then
    qml_bin=/usr/lib/qt6/bin/qml
  else
    printf 'skip: qml is not installed (qt6-declarative)\n'
    exit 0
  fi
fi

work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
cp "$state_qml" "$work/KeybindsState.qml"
cp "$fixtures/keybinds-refresh/KeybindsRefreshSmoke.qml" "$work/"
printf 'singleton KeybindsState 1.0 KeybindsState.qml\n' > "$work/qmldir"
mkdir -p "$work/modules"
cp -R "$fixtures/qml-fake-quickshell/Quickshell" "$work/modules/"

log="$work/smoke.log"
status=0
(
  cd "$work"
  export QML_IMPORT_PATH="$work/modules${QML_IMPORT_PATH:+:$QML_IMPORT_PATH}"
  export QT_QPA_PLATFORM=offscreen QT_MESSAGE_PATTERN='%{message}'
  timeout 30 "$qml_bin" --apptype core KeybindsRefreshSmoke.qml
) >"$log" 2>&1 || status=$?

# A crash, a timeout (124) or a bad exit after the success line is still a failure.
if ((status != 0)); then
  cat "$log" >&2
  fail "qml exited with status $status"
fi
grep -q '^FAIL' "$log" && { cat "$log" >&2; fail 'refresh smoke reported failures'; }
grep -q 'ok: KeybindsState collector refresh' "$log" \
  || { cat "$log" >&2; fail 'refresh smoke did not finish'; }
if grep -Ei 'error|warning|unavailable' "$log" | grep -v '^ok ' >/dev/null; then
  cat "$log" >&2
  fail 'refresh smoke logged a QML error'
fi
printf 'ok: KeybindsState skips unchanged collector output (%s checks)\n' "$(grep -c '^ok  ' "$log")"
