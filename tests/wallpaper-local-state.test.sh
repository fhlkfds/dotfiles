#!/usr/bin/env bash
# WallpaperState.qml's local gallery refresh: the pure parser under node, then
# the real WallpaperState.qml under a headless `qml` with stand-in
# Quickshell/Quickshell.Io modules whose Process serves the output of the real
# hypr-wallpaper-picker. A stub Process answers at once, so this proves the
# state logic (parse, rebuild or keep, errors, selection), not process timing.
set -euo pipefail

repo_root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
shell_dir="$repo_root/quickshell/.config/quickshell"
picker="$repo_root/hypr/.local/bin/hypr-wallpaper-picker"

fail() {
  printf 'FAIL: %s\n' "$1" >&2
  exit 1
}

if command -v node >/dev/null 2>&1; then
  node "$repo_root/tests/wallpaper.logic.test.js" "$shell_dir/wallpaper/WallpaperLogic.js"
else
  printf 'skip: node not installed, WallpaperLogic.js not run\n'
fi

qml_bin=${WALLPAPER_QML:-$(command -v qml6 || command -v qml || true)}
if [[ -z "$qml_bin" ]] || ! command -v jq >/dev/null 2>&1; then
  printf 'skip: qml or jq not installed, WallpaperState.qml not run\n'
  exit 0
fi

# The verdict is qml's exit code, never its console output: Qt may send console.log
# to journald, drop it under logging rules or prefix it (on Arch CI the output
# never reached the test). 42 means every one of the expected checks ran and
# passed; 43 a check failed or fewer ran; 45 the driver threw. console.log keeps
# the readable per-check lines for diagnosis.
expected_checks=49

test_root=$(mktemp -d -t wallpaper-state-test.XXXXXX)
trap 'rm -rf -- "$test_root"' EXIT
h="$test_root/h"
mkdir -p "$h/Quickshell/Io" "$test_root/lib/Sub Dir"

# Stand-ins for the two Quickshell modules WallpaperState imports.
cat > "$h/Quickshell/qmldir" <<'QML'
module Quickshell
Singleton 1.0 Singleton.qml
singleton Quickshell 1.0 Quickshell.qml
QML
printf 'import QtQml\nQtObject { default property list<QtObject> data }\n' > "$h/Quickshell/Singleton.qml"
printf 'pragma Singleton\nimport QtQml\nQtObject { function env(n) { return n === "HOME" ? "/home/test" : "" } }\n' \
  > "$h/Quickshell/Quickshell.qml"
cat > "$h/Quickshell/Io/qmldir" <<'QML'
module Quickshell.Io
Process 1.0 Process.qml
StdioCollector 1.0 StdioCollector.qml
QML
printf 'import QtQml\nQtObject { property string text: "" }\n' > "$h/Quickshell/Io/StdioCollector.qml"
cat > "$h/Quickshell/Io/Process.qml" <<'QML'
import QtQml
import "../.." as H
QtObject {
  property var command: []
  property var stdout
  property var stderr
  property bool running: false
  signal exited(int code)
  onRunningChanged: {
    if (!running) return
    H.Fake.calls.push(command.slice(1).join(" "))
    if (command[1] === "search") { H.Fake.search = this; return }
    const isIndex = command[1] === "index"
    if (isIndex) {
      stdout.text = H.Fake.next()
      stderr.text = H.Fake.err
    }
    running = false
    exited(isIndex ? H.Fake.code : 0)
  }
}
QML
cat > "$h/Fake.qml" <<'QML'
pragma Singleton
import QtQml
QtObject {
  property string text: ""      // what the next `index` prints
  property string err: ""
  property int code: 0
  property var calls: []
  property var search: null
  function next() { return text }
}
QML
printf 'singleton WallpaperState 1.0 WallpaperState.qml\nsingleton Fake 1.0 Fake.qml\n' > "$h/qmldir"
cp "$shell_dir/WallpaperState.qml" "$h/"
cp -R "$shell_dir/wallpaper" "$h/"

# Real picker output, legacy and new, for a library full of awkward names.
lib="$test_root/lib"
for name in 'Zebra.PNG' 'apple.jpg' 'Éclair.jpg' '_under.png' 'a b.jpg' 'q"uote.jpg' 'back\slash.png' \
    $'tab\there.jpg' $'nl\nname.png' $'esc\e[0m.png' $'del\x7f.jpg' '雪 景色.png' '😀.jpg' 'Sub Dir/in sub.jpg'; do
  printf x > "$lib/$name"
done
for raw in 'bad\377utf8.jpg' 'over\300\200long.png' 'sur\355\240\200rogate.png' 'big\364\220\200\200.png' 'trunc\342\200.jpg'; do
  printf x > "$lib/$(printf "$raw")"
done
printf x > "$lib/literal-$(printf '\357\277\275').jpg"
mkdir -p "$test_root/stub"
printf '#!/bin/sh\nexit 0\n' > "$test_root/stub/notify-send"
chmod +x "$test_root/stub/notify-send"
PATH="$test_root/stub:$PATH" HYPR_WALLPAPER_DIR="$lib" "$picker" index > "$test_root/legacy.json"
PATH="$test_root/stub:$PATH" HYPR_WALLPAPER_DIR="$lib" "$picker" index --paths > "$test_root/paths.json"

cat > "$h/main.qml" <<QML
import QtQuick
import QtQml
QtObject {
  id: app
  readonly property int expectedChecks: $expected_checks
  property int passes: 0
  property int fails: 0
  property int listChanges: 0
  readonly property var weird: read("file://$test_root/paths.json")
  readonly property var legacyText: read("file://$test_root/legacy.json")
  function read(url) {
    const x = new XMLHttpRequest(); x.open("GET", url, false); x.send()
    return x.responseText
  }
  function check(name, cond) {
    console.log((cond ? "ok   " : "FAIL ") + name)
    if (cond) passes++; else fails++
  }
  function lib(names) { return JSON.stringify(names.map(n => "/w/" + n)) + "\n" }
  function reopen() { WallpaperState.togglePanel("DP-1"); WallpaperState.togglePanel("DP-1") }
  function locals() { return WallpaperState.filtered.filter(i => i.kind === "local") }
  // The list WallpaperState built before the paths format: parse the old
  // index text and map it the old way.
  function legacyEntries(text) {
    return JSON.parse(text).items.map(item =>
      WallpaperState.entry("local", item.slug, item.name, item.wallpaper, { path: item.path }))
  }
  property Connections watch: Connections {
    target: WallpaperState
    function onLocalItemsChanged() { app.listChanges++ }
  }
  function run() {
    const WS = WallpaperState, F = Fake

    // The very first run printing nothing (exit 0) is an error, not "unchanged".
    F.text = ""
    WS.togglePanel("DP-1")
    check("first run, empty output: error, no list", WS.lastError.indexOf("Could not read the wallpaper list") === 0 && WS.localItems.length === 0)
    WS.togglePanel("DP-1")
    F.text = lib(["a.png", "b.png", "c.jpg"])
    WS.togglePanel("DP-1")
    check("asks the picker for the compact list", F.calls[0] === "index --paths")
    check("first open: 3 wallpapers + the search entry", WS.localItems.length === 3 && WS.filtered.length === 4)
    check("entry fields: slug, path and wallpaper are the path, name is the file name",
      WS.localItems[2].slug === "/w/c.jpg" && WS.localItems[2].path === "/w/c.jpg"
      && WS.localItems[2].wallpaper === "/w/c.jpg" && WS.localItems[2].name === "c.jpg"
      && WS.localItems[2].kind === "local")
    check("selection starts at 0", WS.selectedIndex === 0 && WS.selected.name === "a.png")
    check("not loading and no error after a refresh", !WS.loading && WS.lastError === "")
    WS.moveSelection(2); check("moved to c.jpg", WS.selected.name === "c.jpg")

    let n = app.listChanges
    reopen()
    check("reopen, same library: list kept, not rebuilt", app.listChanges === n && WS.localItems.length === 3)
    check("reopen resets selection to the first item", WS.selectedIndex === 0)
    WS.activeSlug = "/w/b.png"
    reopen()
    check("reselect lands on the active wallpaper", WS.selected && WS.selected.slug === "/w/b.png")

    F.text = lib(["a.png", "b.png", "c.jpg", "d.png"]); n = app.listChanges
    reopen()
    check("a wallpaper added: list rebuilt", app.listChanges === n + 1 && WS.localItems.length === 4)
    F.text = lib(["a.png", "b.png", "c.jpg", "e.png"]); n = app.listChanges
    reopen()
    check("one replaced by another (same count): list rebuilt", app.listChanges === n + 1 && WS.localItems[3].name === "e.png")
    F.text = lib(["b.png"])
    reopen()
    check("removals picked up, active wallpaper still selected", WS.localItems.length === 1 && WS.selected.slug === "/w/b.png")
    F.text = lib(["a.png", "b.png", "c.jpg"])
    reopen()
    check("back to 3: rebuilt from the new text, not an older copy", WS.localItems.length === 3)

    F.text = "[]\n"
    reopen()
    check("empty library: no wallpapers, only the search entry", WS.localItems.length === 0 && WS.filtered.length === 1
      && WS.selected.kind === "search" && WS.lastError === "")
    F.text = lib(["a.png", "b.png"])
    reopen()
    check("library back after empty", WS.localItems.length === 2)

    for (const bad of ["{not json", "", "{}", '{"items":[]}', '["/w/a.png",1]', '["",]', "null"]) {
      F.text = bad
      reopen()
      check("bad text [" + bad + "]: error shown, previous list kept",
        WS.lastError.indexOf("Could not read the wallpaper list") === 0 && WS.localItems.length === 2)
      F.text = lib(["a.png", "b.png"])
      reopen()
      check("valid text after [" + bad + "] clears the error", WS.lastError === "" && WS.localItems.length === 2)
    }
    F.text = "{not json"; reopen(); const first = WS.lastError
    F.text = "{not json"; reopen()
    check("the same bad text twice still reports an error", first !== "" && WS.lastError !== "")
    F.text = lib(["a.png", "b.png", "z.png"])
    reopen()
    check("a changed library after an error is picked up", WS.localItems.length === 3 && WS.lastError === "")

    F.code = 1; F.err = "boom\n"
    reopen()
    check("non-zero exit: its message, list kept", WS.lastError === "boom" && WS.localItems.length === 3)
    F.err = ""; F.text = lib(["a.png", "b.png"])
    reopen()
    check("non-zero exit without a message: generic error, list kept", WS.lastError === "Could not list wallpapers" && WS.localItems.length === 3)
    F.code = 0
    reopen()
    check("exit 0 again recovers and rebuilds", WS.lastError === "" && WS.localItems.length === 2)

    WS.setQuery("B")
    check("filter matches a name, case-insensitively", locals().length === 1 && locals()[0].name === "b.png")
    check("filter keeps the selection on the same wallpaper", WS.selected.name === "b.png")
    WS.setQuery("/w/a")
    check("filter matches the folder part of the path", locals().length === 1 && locals()[0].name === "a.png")
    WS.setQuery("")

    // the real picker's output, awkward names included
    F.text = app.weird
    WS.activeSlug = ""
    reopen()
    // The old index lists a name that is not UTF-8 under a mangled spelling (U+FFFD)
    // that is no file; the compact list leaves it out. Everything else is identical.
    const all = legacyEntries(app.legacyText)
    const old = all.filter(i => i.path.indexOf("\ufffd") < 0 || i.name === "literal-\ufffd.jpg")
    check("old index has the 5 bad-UTF-8 names under mangled spellings", all.length - old.length === 5 && all.length === 20)
    check("awkward library: as many entries as the old index minus those", WS.localItems.length === old.length && old.length === 15)
    check("a real U+FFFD name is listed once, as itself", WS.localItems.filter(i => i.name === "literal-\ufffd.jpg").length === 1
      && WS.localItems.filter(i => i.path.indexOf("\ufffd") >= 0).length === 1)
    check("awkward library: every entry equals the one the old index built",
      JSON.stringify(WS.localItems) === JSON.stringify(old))
    check("awkward library: order is the picker's", WS.localItems.map(i => i.path).join("|") === old.map(i => i.path).join("|"))
    const nl = WS.localItems.filter(i => i.path.indexOf("\n") >= 0)
    check("a name with a newline is one entry, name after the last slash", nl.length === 1 && nl[0].name === "nl\nname.png")
    check("a name with quote and backslash", WS.localItems.some(i => i.name === 'q"uote.jpg') && WS.localItems.some(i => i.name === "back\\\\slash.png"))
    WS.setQuery("雪")
    check("filter works on non-ASCII names", locals().length === 1 && locals()[0].name === "雪 景色.png")
    WS.setQuery("")
    WS.selectLast(); check("selectLast lands on the search entry", WS.selected.kind === "search")
    WS.enterSearch(); WS.setQuery("lake"); WS.search(1)
    WS.togglePanel("DP-2")
    check("moving the panel stops the old search", F.search && !F.search.running && WS.panelScreen === "DP-2")
    F.search.exited(143)
    check("late search exit leaves the new panel alone", WS.mode === "local" && WS.lastError === "" && !WS.loading)
  }
  Component.onCompleted: {
    try { run() } catch (e) { console.log("FAIL driver threw: " + e); Qt.exit(45); return }
    console.log("count " + passes + " passed, " + fails + " failed, " + expectedChecks + " expected")
    Qt.exit(passes === expectedChecks && fails === 0 ? 42 : 43)
  }
}
QML

log="$test_root/qml.log"
qml_rc=0
(
  cd "$h"
  QML_IMPORT_PATH="$h${WALLPAPER_QML_IMPORT_PATH:+:$WALLPAPER_QML_IMPORT_PATH}" \
    QT_QPA_PLATFORM=offscreen QML_XHR_ALLOW_FILE_READ=1 QT_MESSAGE_PATTERN='%{message}' \
    QT_LOGGING_TO_CONSOLE=1 QT_FORCE_STDERR_LOGGING=1 \
    timeout 60 "$qml_bin" --apptype core main.qml
) >"$log" 2>&1 || qml_rc=$?
if [[ -s "$log" ]]; then
  cat "$log"
else
  printf 'note: qml printed no console output; the verdict is its exit code\n'
fi
case $qml_rc in
  42) ;;
  43) fail "a WallpaperState check failed, or fewer than $expected_checks checks ran" ;;
  45) fail 'the WallpaperState driver threw' ;;
  124) fail 'qml timed out running the WallpaperState driver' ;;
  *) fail "qml exited $qml_rc without the success code 42 (driver never finished, or qml could not load it)" ;;
esac
printf 'ok: WallpaperState.qml (%s checks)\n' "$expected_checks"
