import QtQuick

// The update menu, under the update item on the bar.
BarMenu {
  id: root
  required property string ownerScreen

  open: UpdatesState.panelVisible && UpdatesState.panelScreen === root.ownerScreen
  onDismissed: UpdatesState.closePanel()

  UpdatesPanelContent {
    width: Math.min(Theme.fs(520), root.maxContentWidth)
    height: Math.min(Theme.fs(520), root.maxContentHeight)
    shown: root.open
    onCloseRequested: {
      UpdatesState.dismiss()
      UpdatesState.closePanel()
    }
  }
}
