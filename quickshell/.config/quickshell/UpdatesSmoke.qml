import Quickshell
import QtQuick
import "SmokeTree.js" as Tree

// The update panel, pill and hover text drawn from hand-made runs. The windows
// around them need a compositor; everything they show is checked here.
Scope {
  id: root
  property int failures: 0
  readonly property var packages: [
    { name: "linux", old: "7.0.5-1", "new": "7.0.6-1", source: "repo" },
    { name: "yay", old: "12.5.0-1", "new": "12.5.1-1", source: "aur" }
  ]

  function check(name, ok) {
    if (!ok)
      root.failures++
    console.log((ok ? "ok   " : "FAIL ") + name)
  }

  function run(phase, extra) {
    UpdatesState.handleRun(JSON.stringify(Object.assign({
      phase: phase, scope: "both", step: "", auth: { needed: false, error: "" },
      cancelling: false, downloaded: 0, done: 0, total: 2, result: "", why: "",
      exit: null, errors: [], started: 100, ended: 0,
      packages: root.packages.map(p => Object.assign({ state: "waiting" }, p))
    }, extra)))
  }

  FloatingWindow {
    color: Theme.bg
    implicitWidth: 560
    implicitHeight: 700
    UpdatesPanelContent { id: panel }
    UpdatesTip { id: tip; anchors.bottom: parent.bottom }
  }

  Timer {
    interval: 400
    running: true
    onTriggered: {
      UpdatesState.setPackages(root.packages)
      root.check("panel offers the update", Tree.shows(panel, "2 updates") && Tree.shows(panel, "Both"))
      root.check("hover box shows old and new version", Tree.shows(tip, "7.0.5-1") && Tree.shows(tip, "7.0.6-1"))

      root.run("auth", { auth: { needed: true, error: "" } })
      root.check("panel asks for the password", Tree.shows(panel, "Password needed"))
      root.run("install", { done: 1, downloaded: 2 })
      root.check("panel counts installed packages", Tree.shows(panel, "1 of 2 installed"))
      root.run("done", { result: "fail", exit: 1, ended: 130, why: "The package server could not be reached." })
      root.check("panel explains a failure", Tree.shows(panel, "Update failed")
        && Tree.shows(panel, "could not be reached") && Tree.shows(panel, "exit code 1"))
      root.run("done", { result: "ok", exit: 0, done: 2, ended: 130, why: "2 packages updated." })
      root.check("panel reports the result", Tree.shows(panel, "2 packages updated.") && Tree.shows(panel, "Took 30 s"))

      console.log(root.failures === 0 ? "ok: Updates panel" : "FAIL Updates panel")
      Qt.quit()
    }
  }
}
