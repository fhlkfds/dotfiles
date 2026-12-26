import QtQuick

// A thin progress line. `ahead` is work prepared but not finished, such as
// packages that are downloaded and wait to be installed.
Item {
  id: root
  property real value: 0
  property real ahead: 0
  property color tint: Theme.menuAccent

  implicitHeight: Theme.fs(5)

  Rectangle {
    anchors.fill: parent
    radius: height / 2
    color: Theme.overlay
  }

  Rectangle {
    width: parent.width * Math.min(1, root.ahead)
    height: parent.height
    radius: height / 2
    color: root.tint
    opacity: 0.38
  }

  Rectangle {
    width: parent.width * Math.min(1, root.value)
    height: parent.height
    radius: height / 2
    color: root.tint
  }
}
