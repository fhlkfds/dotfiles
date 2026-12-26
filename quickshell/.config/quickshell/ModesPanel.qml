import QtQuick

// The Desktop modes menu, hung from its button on the bar. The keybind opens
// it in the same place.
BarMenu {
  id: root
  required property string ownerScreen

  open: ModesState.panelVisible && ModesState.panelScreen === root.ownerScreen
  onDismissed: ModesState.close()
  onOpenChanged: {
    content.reset()
    if (root.open) content.forceActiveFocus()
  }

  ModesPanelContent {
    id: content
    width: Math.min(Theme.fs(480), root.maxContentWidth)
    onDismissed: ModesState.close()
    onScheduleRequested: {
      ModesState.close()
      NightLightState.togglePanel(root.ownerScreen)
    }
  }
}
