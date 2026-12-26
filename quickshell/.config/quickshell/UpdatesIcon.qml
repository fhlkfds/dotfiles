import Quickshell
import QtQuick
import "updates/UpdatesLogic.js" as Logic

// Pending updates on the bar. A notification, not a permanent fixture: a clean
// check that finds nothing shows nothing. A failed check is not a clean zero,
// so it stays visible; otherwise a missing checkupdates or an AUR rate limit
// would look exactly like an up-to-date system.
BarButton {
  id: root
  property string screenName: ""
  readonly property bool failed: UpdatesState.view === "fail"

  visible: UpdatesState.shown
  glyph: ({ run: "󰇚", auth: "󰌾", fail: "󰀦", cancel: "󰓛", ok: "󰄬" })[UpdatesState.view]
    || "󰚰"
  label: UpdatesState.pill || "!"
  progress: UpdatesState.view === "run" ? Logic.fraction(UpdatesState.run) : -1
  open: UpdatesState.panelVisible && UpdatesState.panelScreen === root.screenName
  // The number runs over its own progress fill, so it takes the plain colour.
  tint: UpdatesState.view === "run" ? Theme.barInk
    : ({ good: Theme.barGood, warn: Theme.barWarn, bad: Theme.barBad })[UpdatesState.tone]
      || (UpdatesState.stale ? Theme.barDim : Theme.barAccent)
  onClicked: UpdatesState.togglePanel(root.screenName)

  PopupWindow {
    visible: root.visible && root.hovered && !root.open
    anchor.item: root
    anchor.edges: Edges.Bottom
    anchor.gravity: Edges.Bottom
    anchor.margins.top: Theme.fs(6)
    color: "transparent"
    implicitWidth: tip.implicitWidth
    implicitHeight: tip.implicitHeight

    UpdatesTip { id: tip }
  }
}
