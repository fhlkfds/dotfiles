import QtQuick
import Quickshell

Scope {
  id: smoke
  property int failures: 0

  QtObject {
    id: modes
    property bool panelVisible: false
    property int closes: 0
    function close() { panelVisible = false; closes += 1 }
  }
  QtObject {
    id: timer
    property bool panelVisible: false
    property int closes: 0
    function close() { panelVisible = false; closes += 1 }
  }
  QtObject {
    id: notes
    property bool panelVisible: false
    property int closes: 0
    function close() { panelVisible = false; closes += 1 }
  }
  QtObject {
    id: compositor
    property var requests: []
    function dispatch(request) { requests = requests.concat([request]) }
  }
  CloseWindowShortcut {
    id: shortcut
    modesState: modes
    timerState: timer
    notesState: notes
    hyprland: compositor
  }

  function check(name, condition) {
    console.log((condition ? "ok   " : "FAIL ") + name)
    if (!condition) failures += 1
  }

  Timer { interval: 1; running: true; onTriggered: smoke.runChecks() }

  function runChecks() {
    modes.panelVisible = true
    shortcut.closeWindow()
    check("Super+Q dismisses desktop modes", !modes.panelVisible && modes.closes === 1)
    check("underlying window stays open", compositor.requests.length === 0)
    shortcut.released()
    check("key release leaves underlying window open", compositor.requests.length === 0)

    shortcut.closeWindow()
    check("Super+Q closes a window when menu is closed",
      compositor.requests.length === 1 && compositor.requests[0] === "hl.dsp.window.close()")
    compositor.requests = []
    modes.panelVisible = true
    shortcut.closeWindow()
    check("reopened menu still protects the underlying window",
      !modes.panelVisible && compositor.requests.length === 0)
    compositor.requests = []
    timer.panelVisible = true
    shortcut.closeWindow()
    check("Super+Q dismisses the timer panel", !timer.panelVisible && timer.closes === 1)
    check("timer panel keeps the underlying window open", compositor.requests.length === 0)
    notes.panelVisible = true
    shortcut.closeWindow()
    check("Super+Q dismisses the notes panel", !notes.panelVisible && notes.closes === 1)
    check("notes panel keeps the underlying window open", compositor.requests.length === 0)
    timer.panelVisible = true
    notes.panelVisible = true
    shortcut.closeWindow()
    check("Super+Q dismisses notes opened over the timer", !notes.panelVisible && !timer.panelVisible)
    notes.panelVisible = true
    timer.panelVisible = true
    shortcut.closeWindow()
    check("Super+Q dismisses only the timer opened over notes", !timer.panelVisible && notes.panelVisible)
    console.log(failures === 0 ? "ok: close window shortcut" : "FAIL: close window shortcut")
    Qt.quit()
  }
}
