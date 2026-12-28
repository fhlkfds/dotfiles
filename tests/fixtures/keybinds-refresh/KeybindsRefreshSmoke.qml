import QtQml
import Quickshell.Io

// Collector refresh behaviour of the real KeybindsState.qml, with the two
// Processes replaced by fakes whose completions the test orders itself.
// tests/keybinds-refresh.test.sh copies this next to KeybindsState.qml.
//
// The verdict is the exit status, not the log: Qt can run with its console
// output muted and still exit 0. Success is exit status 42, and only after
// exactly `expectedChecks` assertions passed with none failing; 1 means a
// failed assertion and 2 means the wrong number of assertions ran.
QtObject {
  id: smoke
  readonly property int expectedChecks: 49
  readonly property int successStatus: 42
  property int passed: 0
  property int failures: 0
  property int rowsEvents: 0
  property int filteredEvents: 0

  property var rowsConnection: Connections {
    target: KeybindsState
    function onRowsChanged() { smoke.rowsEvents += 1 }
    function onFilteredChanged() { smoke.filteredEvents += 1 }
  }

  function check(name, condition) {
    if (condition) {
      smoke.passed += 1
      console.log("ok   " + name)
    } else {
      console.log("FAIL " + name)
      smoke.failures += 1
    }
  }

  // Fixture binds. Each call builds a fresh string, as every process run does,
  // so a match has to be by content and never by identity.
  function bind(mod, key, description, arg) {
    return { modmask: mod, key: key, description: description,
             dispatcher: "exec", arg: arg, mouse: false }
  }
  function collectorText() {
    return JSON.stringify([
      bind(64, "Return", "terminal", "kitty"),
      bind(64, "C", "calculator", "calc"),
      bind(64, "T", "timer", "timer"),
      bind(64, "N", "quick notes", "notes")
    ])
  }
  function changedText() {
    return JSON.stringify([
      bind(64, "Return", "terminal", "kitty"),
      bind(64, "C", "calculator", "calc")
    ])
  }
  function hyprctlText() {
    return JSON.stringify([
      bind(64, "Return", "terminal", "kitty"),
      bind(64, "B", "browser", "firefox"),
      bind(64, "M", "lmenu root", "lmenu")
    ])
  }

  function descriptions() {
    return KeybindsState.rows.map(r => r.description).join(",")
  }

  // One open: refresh, then answer the collector.
  function open(code, out, err) {
    KeybindsState.refresh()
    return FakeIo.finish("keybinds-collector", code, out, err === undefined ? "" : err)
  }

  Component.onCompleted: {
    // --- an empty successful run never counts as "unchanged" ----------------
    // Nothing has been built yet, so any stale-state shortcut would match "".
    smoke.open(0, "")
    smoke.check("empty collector output falls back to hyprctl",
                FakeIo.count("hyprctl binds") === 1)
    FakeIo.finish("hyprctl binds", 0, smoke.hyprctlText(), "")
    smoke.check("fallback rows come from hyprctl",
                smoke.descriptions() === "terminal,browser,lmenu root")

    // --- unchanged bytes ---------------------------------------------------
    smoke.open(0, smoke.collectorText())
    smoke.check("first collector output replaces the fallback rows",
                smoke.descriptions() === "terminal,calculator,quick notes,timer")
    smoke.check("collector output is not re-run through hyprctl",
                FakeIo.count("hyprctl binds") === 0)

    const builtRows = KeybindsState.rows
    KeybindsState.query = "calc"
    KeybindsState.selectedIndex = 0
    KeybindsState.lastError = "stale failure"
    const rowsBefore = smoke.rowsEvents
    const filteredBefore = smoke.filteredEvents
    smoke.open(0, smoke.collectorText())
    smoke.check("unchanged output does not touch rows", smoke.rowsEvents === rowsBefore)
    smoke.check("unchanged output does not refilter", smoke.filteredEvents === filteredBefore)
    smoke.check("unchanged output keeps the same rows array", KeybindsState.rows === builtRows)
    smoke.check("unchanged output keeps the query", KeybindsState.query === "calc")
    smoke.check("unchanged output keeps the selection", KeybindsState.selectedIndex === 0)
    smoke.check("unchanged output still clears an earlier error", KeybindsState.lastError === "")
    smoke.check("unchanged output starts no fallback", FakeIo.count("hyprctl binds") === 0)

    KeybindsState.query = ""
    KeybindsState.selectedIndex = 2
    smoke.open(0, smoke.collectorText())
    smoke.check("unchanged output keeps a later selection", KeybindsState.selectedIndex === 2)
    smoke.check("the selected row is still the same row",
                KeybindsState.selected.description === "quick notes")

    // Same length, different bytes: only the content decides.
    const sameLength = smoke.collectorText().replace('"kitty"', '"kitti"')
    smoke.check("the same-length fixture really differs",
                sameLength.length === smoke.collectorText().length && sameLength !== smoke.collectorText())
    smoke.open(0, sameLength)
    smoke.check("same-length output with other bytes rebuilds",
                KeybindsState.rows.some(r => r.arg === "kitti"))
    smoke.open(0, smoke.collectorText())
    smoke.check("and the original bytes rebuild back",
                KeybindsState.rows.some(r => r.arg === "kitty") && !KeybindsState.rows.some(r => r.arg === "kitti"))
    KeybindsState.query = ""
    KeybindsState.selectedIndex = 2

    // The clamp a rebuild would apply still applies when the rebuild is skipped.
    KeybindsState.selectedIndex = 135
    smoke.open(0, smoke.collectorText())
    smoke.check("unchanged output still clamps an out-of-range selection",
                KeybindsState.selectedIndex === 0)
    smoke.check("the clamped selection is a real row", KeybindsState.selected !== null)
    KeybindsState.selectedIndex = 3
    smoke.open(0, smoke.collectorText())
    smoke.check("unchanged output keeps the last valid selection", KeybindsState.selectedIndex === 3)
    KeybindsState.selectedIndex = 2

    // --- changed bytes -----------------------------------------------------
    const changedBefore = smoke.rowsEvents
    smoke.open(0, smoke.changedText())
    smoke.check("changed output replaces the rows once", smoke.rowsEvents === changedBefore + 1)
    smoke.check("changed output builds the new rows",
                smoke.descriptions() === "terminal,calculator")
    smoke.check("a selection past the shorter list returns to the top",
                KeybindsState.selectedIndex === 0)
    smoke.open(0, smoke.collectorText())
    smoke.check("going back to earlier output rebuilds it",
                smoke.descriptions() === "terminal,calculator,quick notes,timer")

    // --- failures and recovery ---------------------------------------------
    const beforeBad = smoke.rowsEvents
    smoke.open(0, "{not json")
    smoke.check("malformed output falls back to hyprctl", FakeIo.count("hyprctl binds") === 1)
    FakeIo.finish("hyprctl binds", 1, "", "no socket")
    smoke.check("malformed output then hyprctl failure reports the error",
                KeybindsState.lastError === "no socket")
    smoke.check("a failed refresh leaves the rows alone",
                smoke.rowsEvents === beforeBad
                && smoke.descriptions() === "terminal,calculator,quick notes,timer")
    smoke.open(0, smoke.collectorText())
    smoke.check("recovery with the same output clears the error", KeybindsState.lastError === "")
    smoke.check("recovery with the same output leaves the rows alone",
                smoke.rowsEvents === beforeBad)

    smoke.open(0, "")
    smoke.check("empty output after a build still falls back", FakeIo.count("hyprctl binds") === 1)
    FakeIo.finish("hyprctl binds", 1, "", "")
    smoke.check("failed fallback without a message reports a default",
                KeybindsState.lastError === "hyprctl binds failed")
    smoke.open(1, "", "collector failed")
    smoke.check("a failing collector falls back", FakeIo.count("hyprctl binds") === 1)
    FakeIo.finish("hyprctl binds", 1, "", "")
    smoke.check("the collector's message is reported when hyprctl says nothing",
                KeybindsState.lastError === "collector failed")
    smoke.open(0, smoke.collectorText())
    smoke.check("a good run after failures clears the error", KeybindsState.lastError === "")

    // --- fallback invalidates what the rows were built from ----------------
    smoke.open(1, "")
    FakeIo.finish("hyprctl binds", 0, smoke.hyprctlText(), "")
    smoke.check("fallback replaces the rows", smoke.descriptions() === "terminal,browser,lmenu root")
    smoke.open(0, smoke.collectorText())
    smoke.check("the earlier collector output rebuilds after a fallback",
                smoke.descriptions() === "terminal,calculator,quick notes,timer")

    // --- overlapping completions -------------------------------------------
    // Run 1 fails and its hyprctl is still in flight when run 2 is answered.
    smoke.open(1, "")
    smoke.check("overlap: first fallback is in flight", FakeIo.count("hyprctl binds") === 1)
    const overlapRows = smoke.rowsEvents
    smoke.open(0, smoke.collectorText())
    smoke.check("overlap: unchanged collector output is skipped", smoke.rowsEvents === overlapRows)
    FakeIo.finish("hyprctl binds", 0, smoke.hyprctlText(), "")
    smoke.check("overlap: the later fallback completion still wins",
                smoke.descriptions() === "terminal,browser,lmenu root")
    smoke.open(0, smoke.collectorText())
    smoke.check("overlap: the next unchanged collector output rebuilds",
                smoke.descriptions() === "terminal,calculator,quick notes,timer")

    // The fallback lands between a build and the same bytes arriving again.
    smoke.open(1, "")
    FakeIo.finish("hyprctl binds", 0, smoke.hyprctlText(), "")
    smoke.open(1, "")
    smoke.open(0, smoke.collectorText())
    smoke.check("overlap: a fallback in flight does not stop a changed build",
                smoke.descriptions() === "terminal,calculator,quick notes,timer")
    FakeIo.finish("hyprctl binds", 0, smoke.hyprctlText(), "")
    smoke.check("overlap: and still lands after it",
                smoke.descriptions() === "terminal,browser,lmenu root")
    smoke.open(0, smoke.collectorText())
    smoke.check("overlap: then the collector output rebuilds again",
                smoke.descriptions() === "terminal,calculator,quick notes,timer")

    // --- any other write to rows invalidates ------------------------------
    KeybindsState.rows = []
    smoke.open(0, smoke.collectorText())
    smoke.check("a direct write to rows is rebuilt over",
                smoke.descriptions() === "terminal,calculator,quick notes,timer")
    KeybindsState.build([bind(64, "X", "close window", "kitty")])
    smoke.open(0, smoke.collectorText())
    smoke.check("a direct build() is rebuilt over",
                smoke.descriptions() === "terminal,calculator,quick notes,timer")

    // --- output that is valid JSON but not a list ---------------------------
    smoke.open(0, "null")
    smoke.check("non-list JSON empties the rows without a fallback",
                KeybindsState.rows.length === 0 && FakeIo.count("hyprctl binds") === 0)
    const nonList = smoke.rowsEvents
    KeybindsState.selectedIndex = 7
    smoke.open(0, "null")
    smoke.check("the same non-list JSON is never treated as unchanged",
                smoke.rowsEvents === nonList + 1)
    smoke.check("non-list JSON leaves the selection unclamped, as before",
                KeybindsState.selectedIndex === 7)
    KeybindsState.selectedIndex = 0
    smoke.open(0, smoke.collectorText())
    smoke.check("a list after non-list JSON rebuilds",
                smoke.descriptions() === "terminal,calculator,quick notes,timer")

    // --- nothing was left running -----------------------------------------
    smoke.check("no process was left pending", FakeIo.pending.length === 0)

    const complete = smoke.passed === smoke.expectedChecks
    console.log(smoke.failures === 0 && complete
      ? "ok: KeybindsState collector refresh"
      : "FAIL: " + smoke.failures + " assertion(s) failed, "
        + smoke.passed + " of " + smoke.expectedChecks + " passed")
    Qt.exit(smoke.failures > 0 ? 1 : (complete ? smoke.successStatus : 2))
  }
}
