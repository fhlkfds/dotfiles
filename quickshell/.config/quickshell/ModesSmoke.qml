import Quickshell
import QtQuick
import "SmokeTree.js" as Tree

// The Desktop modes button and menu drawn from hand-made states. The window
// around the menu needs a compositor; what it shows and sends is checked here.
Scope {
  id: root
  property int failures: 0

  function check(name, ok) {
    if (!ok) root.failures++
    console.log((ok ? "ok   " : "FAIL ") + name)
  }

  function status(changes) {
    ModesState.applyStatus(JSON.stringify({
      daemon: true,
      settings: { duration_presets: ["30m", "1h"] },
      modes: ["night-light", "do-not-disturb", "stay-awake", "screensaver-auto"].map(name =>
        Object.assign({ name: name, desired: false, observed: false, available: true }, changes[name]))
    }))
  }

  FloatingWindow {
    color: Theme.bg
    implicitWidth: 500
    implicitHeight: 700
    ModesPanelContent { id: menu; width: 480 }
    ModeIndicators { id: pill; screenName: "fixture"; anchors.bottom: parent.bottom }
  }

  Timer {
    id: start
    interval: 400
    running: true
    onTriggered: {
      root.status({ "stay-awake": { observed: true }, "do-not-disturb": { available: false, error: "No notification service" } })
      ModesState.togglePanel("fixture")
      const awake = Tree.named(menu, "mode-stay-awake")
      const quiet = Tree.named(menu, "mode-do-not-disturb")
      root.check("the menu opens", ModesState.panelVisible)
      root.check("an active mode is switched on", Tree.named(awake, "switch-stay-awake").on)
      root.check("an unavailable mode says why and cannot be switched",
                 Tree.shows(quiet, "No notification service") && !Tree.named(quiet, "switch-do-not-disturb").enabled)
      root.check("presets come from the settings", Tree.button(awake, "30m") !== null && Tree.button(awake, "1h") !== null)
      root.check("the screensaver has no lengths of time",
                 !Tree.button(Tree.named(menu, "mode-screensaver-auto"), "30m"))

      Tree.button(awake, "30m").clicked()
      preset.start()
    }
  }

  Timer {
    id: preset
    interval: 500
    onTriggered: {
      const awake = Tree.named(menu, "mode-stay-awake")
      Tree.button(awake, "Other").clicked()
      root.check("Other opens a box for a typed length", menu.customMode === "stay-awake" && Tree.button(awake, "Set") !== null)
      root.check("Set waits for a length", !Tree.button(awake, "Set").enabled)
      const box = awake.children[0].children[1].children.find(child => child.validator !== undefined)
      box.text = "45m"
      box.accepted()
      custom.start()
    }
  }

  Timer {
    id: custom
    interval: 500
    onTriggered: {
      root.check("the box closes once the length is set", menu.customMode === "")
      ModesState.daemonRunning = false
      root.check("a stopped daemon is mentioned", Tree.shows(menu, "Expiry daemon is not running"))
      if (root.failures === 0) console.log("ok: Desktop modes menu")
      Qt.quit()
    }
  }
}
