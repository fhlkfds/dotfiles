import QtQuick

// An on/off switch. `on` follows the caller's state; `toggled` asks for a flip.
Item {
  id: root
  property bool on: false
  signal toggled()

  implicitWidth: Theme.fs(40)
  implicitHeight: Theme.fs(26)
  opacity: root.enabled ? 1 : Theme.opacityUnavailable

  Rectangle {
    anchors.verticalCenter: parent.verticalCenter
    width: parent.width
    height: Theme.fs(22)
    radius: height / 2
    color: root.on ? Theme.accent : "transparent"
    border.width: root.on ? 0 : Theme.fs(2)
    border.color: Theme.menuDim

    Rectangle {
      anchors.verticalCenter: parent.verticalCenter
      width: Theme.fs(root.on ? 16 : 12)
      height: width
      radius: width / 2
      x: root.on ? parent.width - width - Theme.fs(3) : Theme.fs(5)
      color: root.on ? Theme.accentInk : Theme.menuDim
      Behavior on x { NumberAnimation { duration: Theme.animFast } }
    }
  }

  MouseArea {
    anchors.fill: parent
    anchors.margins: -Theme.fs(4)
    cursorShape: Qt.PointingHandCursor
    onClicked: root.toggled()
  }
}
