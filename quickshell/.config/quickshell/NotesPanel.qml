import QtQuick
import Quickshell
import Quickshell.Wayland

// Quick notes panel (SUPER+Z or lmenu). One instance per monitor, only the one
// matching panelScreen visible, same layer-shell shape as TimerPanel. Escape,
// a click outside, the key again and SUPER+Q all close it, and all of them
// save first.
PanelWindow {
  id: panel
  required property string ownerScreen

  visible: NotesState.panelVisible && NotesState.panelScreen === ownerScreen
  anchors { top: true; bottom: true; left: true; right: true }
  exclusionMode: ExclusionMode.Ignore
  color: "transparent"
  WlrLayershell.layer: WlrLayer.Overlay
  WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive
  WlrLayershell.namespace: "quickshell-notes"

  MouseArea { anchors.fill: parent; onClicked: NotesState.close() }

  Rectangle {
    anchors.top: parent.top
    anchors.topMargin: Theme.barHeight + Theme.fs(60)
    anchors.horizontalCenter: parent.horizontalCenter
    width: Math.min(Theme.fs(820), parent.width - 2 * Theme.gapXL)
    height: Math.min(Theme.fs(460), parent.height - y - Theme.gapXL)
    radius: Theme.menuRadius
    color: Theme.bg
    border.width: Theme.menuBorderWidth
    border.color: Theme.borderActive1
    MouseArea { anchors.fill: parent }

    NotesPanelContent {
      anchors.fill: parent
      shown: panel.visible
      onCloseRequested: NotesState.close()
    }
  }
}
