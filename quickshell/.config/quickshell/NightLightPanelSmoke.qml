import Quickshell
import QtQuick
import "SmokeTree.js" as Tree

// The Night light menu drawn from hand-made schedules. The window around it
// needs a compositor; everything it shows and sends is checked here.
Scope {
  id: root
  property int failures: 0

  function check(name, ok) {
    if (!ok) root.failures++
    console.log((ok ? "ok   " : "FAIL ") + name)
  }

  FloatingWindow {
    color: Theme.bg
    implicitWidth: 460
    implicitHeight: 600
    NightLightPanelContent { id: menu; width: 430 }
  }

  Timer {
    interval: 800
    running: true
    onTriggered: {
      const s = NightLightState
      root.check("sunset times come from the status read at start",
                 Tree.shows(menu, "On now") && Tree.shows(menu, "At sunset") && Tree.shows(menu, "Sunset "))
      s.togglePanel("fixture")
      root.check("the menu opens", s.panelVisible && s.panelScreen === "fixture")

      s.today = { kind: "polar-night" }
      root.check("no sunrise is explained and has no times to move",
                 Tree.shows(menu, "does not rise") && !Tree.button(menu, "+15m"))

      s.actionBusy = true  // queue commands instead of running them
      s.mode = "fixed"
      root.check("set times offers hours and minutes",
                 Tree.shows(menu, "9:00 PM") && Tree.button(menu, "+1h") !== null)
      Tree.button(menu, "+1h").clicked()
      root.check("+1h moves the first time", s.onTime === "22:00" && Tree.shows(menu, "10:00 PM"))

      s.mode = "off"
      root.check("no schedule hides the times", !Tree.button(menu, "+5m") && Tree.shows(menu, "only changes when you switch it"))
      Tree.named(menu, "light-switch").toggled()
      root.check("the switch turns the light off", s.light === false && Tree.shows(menu, "Off now"))

      Tree.button(menu, "Edit").clicked()
      root.check("Edit opens the boxes", Tree.button(menu, "Save") !== null)
      Tree.button(menu, "Save").clicked()
      root.check("Save sends the place", s.pendingCommands.some(c => c.join(" ").endsWith("set-location 41.8781 -87.6298")))
      s.location = { latitude: 60, longitude: 10, source: "saved" }
      root.check("a new place closes the boxes", !Tree.button(menu, "Save") && Tree.shows(menu, "60.00, 10.00"))

      s.lastError = "Schedule file is damaged"
      root.check("a problem is shown", Tree.shows(menu, "Schedule file is damaged"))
      if (root.failures === 0) console.log("ok: Night light menu")
      Qt.quit()
    }
  }
}
