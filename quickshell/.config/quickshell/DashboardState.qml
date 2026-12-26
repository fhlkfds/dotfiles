pragma Singleton
import Quickshell
import QtQuick

// Open/closed state for the clock dashboard. Same per-screen popup convention
// as MediaState / NetworkState / AudioState: the bar instance whose clock was
// clicked is the one that shows the panel.
Singleton {
  id: root

  property bool panelVisible: false
  property string panelScreen: ""

  function togglePanel(screenName) {
    if (panelVisible && panelScreen === screenName) {
      panelVisible = false
      return
    }
    if (screenName === "")
      return
    panelScreen = screenName
    panelVisible = true
  }
}
