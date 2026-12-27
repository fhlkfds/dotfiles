import QtQuick
import Quickshell

PopupWindow {
  id: panel
  required property Item anchorItem
  required property string ownerScreen

  visible: BluetoothState.panelVisible && BluetoothState.panelScreen === ownerScreen
  grabFocus: true
  anchor.item: anchorItem
  anchor.edges: Edges.Bottom
  anchor.gravity: Edges.Bottom
  anchor.margins.top: Theme.gapS
  implicitWidth: Theme.fs(408)
  implicitHeight: Math.min(Theme.fs(620), body.implicitHeight + Theme.gapL * 2)
  color: Theme.bg

  onVisibleChanged: {
    body.address = ""
    if (visible)
      body.forceActiveFocus()
  }

  Rectangle {
    objectName: "bluetoothPanel"
    anchors.fill: parent
    color: Theme.bg
    BluetoothPanelContent {
      id: body
      anchors.fill: parent
      anchors.margins: Theme.gapL
    }
  }
}
