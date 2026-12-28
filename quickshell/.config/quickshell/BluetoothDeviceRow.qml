import QtQuick

// Reuse the same targets when a device moves between sections. Clicking a
// connected mouse's name opens its settings without disconnecting it.
Rectangle {
  id: root
  required property var model
  signal manage(string address)

  readonly property string address: model.address
  readonly property bool known: model.paired || model.connected
  readonly property string pending: BluetoothState.pendingFor(address)
  readonly property bool failed: BluetoothState.errorAddress === address
                              && BluetoothState.lastError !== ""
  readonly property bool ready: BluetoothState.powered && pending === ""

  implicitHeight: Theme.fs(56)
  radius: Theme.fs(9)
  color: hover.containsMouse || activeFocus ? Theme.surface : "transparent"
  activeFocusOnTab: ready && known
  Keys.onReturnPressed: if (ready && known) manage(address)
  Keys.onMenuPressed: if (ready && known) manage(address)

  MouseArea {
    id: hover
    anchors.fill: parent
    hoverEnabled: true
    enabled: root.ready
    acceptedButtons: root.known ? Qt.LeftButton | Qt.RightButton : Qt.LeftButton
    cursorShape: Qt.PointingHandCursor
    onClicked: {
      if (root.known)
        root.manage(root.address)
      else
        BluetoothState.pairDevice(root.model)
    }
  }

  Rectangle {
    id: symbol
    anchors.left: parent.left
    anchors.leftMargin: Theme.gapS
    anchors.verticalCenter: parent.verticalCenter
    width: Theme.fs(36)
    height: width
    radius: width / 2
    color: root.model.connected ? Theme.withAlpha(Theme.accent, 0.15) : Theme.bgDeep
    MenuText {
      anchors.centerIn: parent
      text: BluetoothState.glyphForDevice(root.model)
      font.family: Theme.glyphFamily
      size: 19
      color: root.model.connected ? Theme.menuAccent : Theme.menuDim
    }
  }

  Column {
    anchors.left: symbol.right
    anchors.leftMargin: Theme.gapM
    anchors.right: actions.left
    anchors.rightMargin: Theme.gapS
    anchors.verticalCenter: parent.verticalCenter
    spacing: Theme.fs(3)

    Row {
      width: parent.width
      spacing: Theme.gapS
      MenuText {
        width: Math.max(0, Math.min(implicitWidth, parent.width - (suffix.visible ? suffix.width + Theme.gapS : 0)))
        text: root.model.name
        elide: Text.ElideRight
        size: 13
        strong: true
      }
      MenuText {
        id: suffix
        anchors.verticalCenter: parent.verticalCenter
        visible: text !== ""
        text: root.model.hint || ""
        size: 11
        color: Theme.menuAccent
      }
    }
    MenuText {
      width: parent.width
      visible: root.failed || root.pending !== ""
      text: root.failed ? BluetoothState.lastError : BluetoothState.actionLabel(root.pending) + "…"
      color: root.failed ? Theme.menuBad : Theme.menuDim
      size: 11
      elide: Text.ElideRight
    }
    BluetoothBattery {
      visible: root.model.battery >= 0 && !root.failed && !root.pending
      level: root.model.battery
      label: root.model.batteryLabel || ""
      barWidth: label ? 0 : Theme.fs(40)
      textSize: 11
    }
  }

  Row {
    id: actions
    anchors.right: parent.right
    anchors.rightMargin: Theme.gapXS
    anchors.verticalCenter: parent.verticalCenter
    spacing: Theme.gapXS
    enabled: root.ready
    MenuButton {
      anchors.verticalCenter: parent.verticalCenter
      size: "small"
      label: root.model.connected ? "Disconnect" : root.model.paired ? "Connect" : "Pair"
      onClicked: BluetoothState.activateDevice(root.model)
    }
    MenuText {
      objectName: "more-" + root.address
      visible: root.known
      width: Theme.fs(32)
      height: width
      horizontalAlignment: Text.AlignHCenter
      verticalAlignment: Text.AlignVCenter
      text: "•••"
      size: 12
      color: more.containsMouse ? Theme.menuAccent : Theme.menuDim
      Accessible.name: "Manage " + root.model.name
      Accessible.role: Accessible.Button
      MouseArea {
        id: more
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: root.manage(root.address)
      }
    }
  }
}
