import QtQuick

BarButton {
  id: root
  required property string screenName

  glyph: BluetoothState.glyph
  tint: BluetoothState.connectedCount > 0 ? Theme.barAccent
      : BluetoothState.powered ? Theme.barInk : Theme.barDim
  open: BluetoothState.panelVisible && BluetoothState.panelScreen === root.screenName
  onClicked: BluetoothState.togglePanel(root.screenName)

  BluetoothPanel {
    anchorItem: root
    ownerScreen: root.screenName
  }
}
