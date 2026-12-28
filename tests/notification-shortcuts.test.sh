#!/usr/bin/env bash
# The four notification keys go through Hyprland global shortcuts to the
# resident shell, and must reach the same service functions that
# `notificationctl` reaches over IPC. The real keybindings.lua runs against a
# capturing `hl`, the real NotificationShortcuts.qml runs under Qt with a
# stand-in Quickshell and a recording service, and the Lua names, the QML
# shortcut names, the IPC handler and notificationctl are cross-checked.
set -euo pipefail

repo_root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
shell_dir="$repo_root/quickshell/.config/quickshell"
notif_dir="$shell_dir/notifications"
test_root=$(mktemp -d -t notification-shortcuts-test.XXXXXX)
trap 'rm -rf -- "$test_root"' EXIT

fail() { printf 'FAIL: %s\n' "$1" >&2; exit 1; }
# The static checks and the Qt run are independent: report both before failing.
static_failed=0

# ---- Lua: the real keybindings.lua, captured -------------------------------
lua_bin=${NOTIFICATION_SHORTCUTS_LUA:-}
if [[ -z $lua_bin ]]; then
  for candidate in lua lua5.4 lua5.3; do
    if command -v "$candidate" >/dev/null 2>&1; then lua_bin=$candidate; break; fi
  done
fi
if [[ -z $lua_bin ]]; then
  printf 'skip: lua not installed, keybindings.lua not captured\n'
else
  hypr_root="$repo_root/hypr/.config/hypr"
  "$lua_bin" - "$hypr_root" >"$test_root/lua.tsv" <<'LUA' || fail 'keybindings.lua did not load under the capturing hl'
local hypr_root = assert(arg[1])
local function stub()
  return setmetatable({}, {
    __index = function(self, key) local v = stub(); rawset(self, key, v); return v end,
    __call = function() return { kind = "stub" } end,
  })
end
hl = stub()
local rows = {}
hl.bind = function(keys, dispatcher, flags)
  local kind, detail = "stub", ""
  if type(dispatcher) == "function" then kind = "function"
  elseif type(dispatcher) == "table" then kind = dispatcher.kind or "stub"; detail = dispatcher.name or dispatcher.command or "" end
  rows[#rows + 1] = table.concat({ keys, flags and flags.description or "", kind, detail }, "\t")
end
hl.dsp.exec_cmd = function(command) return { kind = "exec_cmd", command = command } end
hl.dsp.global = function(name) return { kind = "global", name = name } end
package.path = hypr_root .. "/?.lua;" .. package.path
dofile(hypr_root .. "/conf/keybindings.lua")
for _, row in ipairs(rows) do print(row) end
LUA
fi

# ---- Python: cross-checks across the Lua, QML, IPC and CLI -----------------
python3 - "$repo_root" "$test_root/lua.tsv" <<'PY' || static_failed=1
import importlib.machinery, importlib.util, re, sys
from pathlib import Path

root = Path(sys.argv[1])
tsv = Path(sys.argv[2])
notif = root / "quickshell/.config/quickshell/notifications"

# One row per key: (Lua keys, palette label, CLI verb, service function).
KEYS = [
    ("SUPER + comma", "dismiss newest notification", "dismiss-one", "dismissOne", "notification-dismiss-one"),
    ("SUPER + SHIFT + comma", "dismiss all notifications", "dismiss-all", "dismissAll", "notification-dismiss-all"),
    ("SUPER + ALT + comma", "invoke newest notification", "invoke-latest", "invokeLatest", "notification-invoke-latest"),
    ("SUPER + SHIFT + ALT + comma", "notification history", "history", "showHistory", "notification-history"),
]

# 1. keybindings.lua: each key is a global shortcut to quickshell:<name>, with
#    the same key and label as before, and no notification key runs a command.
if tsv.exists() and tsv.stat().st_size:
    rows = [line.split("\t") for line in tsv.read_text().splitlines()]
    by_keys = {r[0]: r for r in rows}
    for keys, label, verb, method, shortcut in KEYS:
        row = by_keys.get(keys)
        assert row, f"missing binding {keys}"
        assert row[1:] == [label, "global", f"quickshell:{shortcut}"], (keys, row)
    leftovers = [r for r in rows if "notificationctl" in r[3] and r[1] in {k[1] for k in KEYS}]
    assert not leftovers, f"notification key still runs notificationctl: {leftovers}"
    names = [r[3] for r in rows if r[2] == "global"]
    assert len(names) == len(set(names)), "two keys share one global shortcut"
    print("ok: keybindings.lua sends the four notification keys to quickshell:notification-*")

# 2. NotificationShortcuts.qml: one GlobalShortcut per key, each calling one
#    service function, and the same description as the palette label.
qml = (notif / "NotificationShortcuts.qml").read_text()
shortcuts = re.findall(
    r'GlobalShortcut\s*\{\s*name:\s*"([^"]+)"\s*description:\s*"([^"]+)"\s*'
    r'onPressed:\s*root\.service\.(\w+)\(\)\s*\}', qml)
assert len(shortcuts) == 4 == qml.count("GlobalShortcut {"), shortcuts
assert not re.search(r"Process|execDetached|onReleased", qml), "a shortcut starts a process"
expected = [(k[4], k[1], k[3]) for k in KEYS]
assert shortcuts == expected, (shortcuts, expected)
print("ok: NotificationShortcuts.qml has one shortcut per key, calling the service directly")

# 3. The same service functions are what the IPC handler and notificationctl use.
service = (notif / "NotificationService.qml").read_text()
ipc = dict(re.findall(r"function (\w+)\(\): string \{ return root\.(\w+)\(\) \}",
                      service[service.index('target: "notifications"'):]))
loader = importlib.machinery.SourceFileLoader("notificationctl", str(root / "hypr/.local/bin/notificationctl"))
spec = importlib.util.spec_from_loader("notificationctl", loader)
module = importlib.util.module_from_spec(spec)
loader.exec_module(module)
for keys, label, verb, method, shortcut in KEYS:
    assert module.PUBLIC_IPC[verb] == method, (verb, module.PUBLIC_IPC[verb], method)
    assert ipc[method] == method, (method, ipc.get(method))
    assert re.search(rf"^  function {method}\(", service, re.M), f"service has no {method}()"
print("ok: shortcut, IPC handler and notificationctl reach the same four service functions")

# 4. The shell registers the shortcuts: qmldir type, instantiated once at the
#    shell root next to the service it drives.
assert "NotificationShortcuts 1.0 NotificationShortcuts.qml" in (notif / "qmldir").read_text()
root_qml = (notif / "NotificationRoot.qml").read_text()
assert root_qml.count("NotificationShortcuts {}") == 1
assert not re.search(r"NotificationShortcuts", (root / "quickshell/.config/quickshell/Bar.qml").read_text())
print("ok: NotificationRoot instantiates the shortcuts once")
PY

# ---- notificationctl is unchanged for scripts: same IPC call per verb ------
cat >"$test_root/quickshell" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$FIXTURE_LOG"
printf 'stub-ok\n'
STUB
chmod +x "$test_root/quickshell"
export NOTIFICATIONCTL_QUICKSHELL="$test_root/quickshell" FIXTURE_LOG="$test_root/ipc.log"
export XDG_STATE_HOME="$test_root/state"
for pair in dismiss-one:dismissOne dismiss-all:dismissAll invoke-latest:invokeLatest history:showHistory; do
  out=$("$repo_root/hypr/.local/bin/notificationctl" "${pair%%:*}") || fail "notificationctl ${pair%%:*} failed"
  [[ $out == stub-ok ]] || fail "notificationctl ${pair%%:*} lost the IPC output: $out"
done
[[ $(cat "$FIXTURE_LOG") == $'ipc call notifications dismissOne\nipc call notifications dismissAll\nipc call notifications invokeLatest\nipc call notifications showHistory' ]] \
  || fail "notificationctl IPC calls changed: $(cat "$FIXTURE_LOG")"
printf 'ok: notificationctl still makes the same IPC call for each key verb\n'

# ---- Qt: the real NotificationShortcuts.qml with a stand-in Quickshell ------
qml_bin=${NOTIFICATION_SHORTCUTS_QML:-}
if [[ -z $qml_bin ]]; then
  for candidate in qml6 qml; do
    if command -v "$candidate" >/dev/null 2>&1; then qml_bin=$candidate; break; fi
  done
fi
if [[ -z $qml_bin ]]; then
  printf 'skip: qml not installed, shortcut dispatch not run\n'
  ((static_failed == 0)) || fail 'wiring cross-check failed'
  exit 0
fi

stub="$test_root/qml"
mkdir -p "$stub/Quickshell/Hyprland" "$stub/notifications"
cat >"$stub/Quickshell/qmldir" <<'EOF'
module Quickshell
Scope 1.0 Scope.qml
EOF
cat >"$stub/Quickshell/Scope.qml" <<'EOF'
import QtQml
QtObject { default property list<QtObject> data }
EOF
cat >"$stub/Quickshell/Hyprland/qmldir" <<'EOF'
module Quickshell.Hyprland
GlobalShortcut 1.0 GlobalShortcut.qml
EOF
cat >"$stub/Quickshell/Hyprland/GlobalShortcut.qml" <<'EOF'
import QtQml
QtObject {
  property string name
  property string description
  property string appid: "quickshell"
  signal pressed()
  signal released()
}
EOF
# The recording service replaces the real singleton; the shortcuts file is the repository's own.
cat >"$stub/notifications/NotificationService.qml" <<'EOF'
pragma Singleton
import QtQml
QtObject {
  property var calls: []
  function record(name) { calls = calls.concat([name]); return "ok" }
  function dismissOne() { return record("dismissOne") }
  function dismissAll() { return record("dismissAll") }
  function invokeLatest() { return record("invokeLatest") }
  function showHistory() { return record("showHistory") }
  function setDnd(v) { return record("setDnd") }
  function clearHistory() { return record("clearHistory") }
}
EOF
cp "$notif_dir/NotificationShortcuts.qml" "$stub/notifications/"
cat >"$stub/notifications/qmldir" <<'EOF'
module Notifications
singleton NotificationService 1.0 NotificationService.qml
NotificationShortcuts 1.0 NotificationShortcuts.qml
EOF
cat >"$stub/driver.qml" <<'EOF'
import QtQml
import "notifications" as N

// The verdict is the process exit code, never the console output: Qt may send
// console.log to journald, drop it under logging rules, or prefix it. 42 means
// all 18 checks passed; 43 a check failed or fewer ran; 44 the watchdog fired;
// 45 the driver threw. console.log keeps the readable per-check lines.
QtObject {
  id: app
  readonly property int expectedChecks: 18
  property int passes: 0
  property int failures: 0
  property var shortcuts: N.NotificationShortcuts { id: group }
  function check(label, ok) {
    if (ok) passes++; else failures++
    console.log((ok ? "NS-CHECK ok   " : "NS-CHECK FAIL ") + label)
  }
  property Timer watchdog: Timer {
    interval: 15000; running: true
    onTriggered: { console.log("NS-CHECK FAIL driver did not finish"); Qt.exit(44) }
  }
  function run() {
    const byName = {}
    for (let i = 0; i < group.data.length; i++) byName[group.data[i].name] = group.data[i]
    const expected = [
      ["notification-dismiss-one", "dismissOne"], ["notification-dismiss-all", "dismissAll"],
      ["notification-invoke-latest", "invokeLatest"], ["notification-history", "showHistory"]]
    check("four shortcuts, quickshell app id", group.data.length === 4
      && group.data.every(s => s.appid === "quickshell"))
    for (const [name, method] of expected) {
      const s = byName[name]
      check("shortcut exists " + name, !!s)
      if (!s) continue
      N.NotificationService.calls = []
      s.pressed()
      check(name + " calls " + method + " once", JSON.stringify(N.NotificationService.calls) === JSON.stringify([method]))
      s.released()
      check(name + " release does nothing", N.NotificationService.calls.length === 1)
      // Repeated keypresses are not merged or dropped: each one is one call.
      for (let i = 0; i < 4; i++) s.pressed()
      check(name + " five presses are five calls", N.NotificationService.calls.length === 5
        && N.NotificationService.calls.every(c => c === method))
    }
    // A service injected through the property is the one that gets called.
    const other = Qt.createQmlObject('import QtQml; QtObject { property var calls: []; function dismissOne() { calls.push("x") } }', app)
    group.service = other
    byName["notification-dismiss-one"].pressed()
    check("service property redirects the call", other.calls.length === 1)
  }
  Component.onCompleted: {
    try { run() } catch (e) { console.log("NS-CHECK FAIL driver threw: " + e); Qt.exit(45); return }
    console.log("NS-CHECK count " + passes + " passed, " + failures + " failed, " + expectedChecks + " expected")
    Qt.exit(passes === expectedChecks && failures === 0 ? 42 : 43)
  }
}
EOF
log="$test_root/qml.log"
# QT_LOGGING_TO_CONSOLE and QT_FORCE_STDERR_LOGGING ask Qt for stderr output, for
# the readable lines only; the exit code below decides the test either way.
qml_rc=0
QML_IMPORT_PATH="$stub${QML_IMPORT_PATH:+:$QML_IMPORT_PATH}" QT_QPA_PLATFORM=offscreen \
  QT_LOGGING_TO_CONSOLE=1 QT_FORCE_STDERR_LOGGING=1 \
  timeout 30 "$qml_bin" "$stub/driver.qml" >"$log" 2>&1 || qml_rc=$?
if [[ -s $log ]]; then
  cat "$log"
else
  printf 'note: qml printed no console output; the verdict is its exit code\n'
fi
case $qml_rc in
  42) ;;
  43) fail 'a shortcut check failed, or fewer than 18 checks ran' ;;
  44) fail 'the shortcut driver did not finish (watchdog)' ;;
  45) fail 'the shortcut driver threw' ;;
  124) fail 'qml timed out running the shortcut driver' ;;
  *) fail "qml exited $qml_rc without the success code 42 (driver never finished, or qml could not load it)" ;;
esac
((static_failed == 0)) || fail 'wiring cross-check failed'
printf 'ok: notification shortcuts dispatch to the service under Qt\n'
