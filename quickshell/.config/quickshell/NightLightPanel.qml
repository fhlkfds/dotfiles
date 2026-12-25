import QtQuick

// The Night light menu, hung from its button on the bar. The keybind and
// lmenu open it in the same place.
BarMenu {
  id: root
  required property string ownerScreen

  open: NightLightState.panelVisible && NightLightState.panelScreen === root.ownerScreen
  onDismissed: NightLightState.close()
  onOpenChanged: {
    content.reset()
    if (root.open) content.forceActiveFocus()
  }

  NightLightPanelContent {
    id: content
    width: Math.min(Theme.fs(430), root.maxContentWidth)
  }
}
