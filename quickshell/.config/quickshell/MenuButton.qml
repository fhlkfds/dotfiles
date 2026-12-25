import QtQuick

// A button in a bar menu. `kind` is "plain", "main" (the likely choice, one
// per menu) or "danger"; `size` is "small", "medium" or "large".
Item {
  id: root
  property string label: ""
  property string kind: "plain"
  property string size: "medium"
  signal clicked()

  readonly property bool main: root.kind === "main"
  readonly property var metrics: ({
    small: { height: 26, padding: 16, text: 11 },
    medium: { height: 32, padding: 24, text: 12 },
    large: { height: 40, padding: 32, text: 14 }
  })[root.size]

  implicitWidth: Math.max(implicitHeight, caption.implicitWidth + Theme.fs(root.metrics.padding))
  implicitHeight: Theme.fs(root.metrics.height)
  opacity: root.enabled ? 1 : 0.6

  Rectangle {
    anchors.fill: parent
    radius: Theme.fs(9)
    color: root.main ? Theme.accent : Theme.surfaceColor
    border.width: root.main ? 0 : 1
    border.color: Theme.overlay
  }

  Rectangle {
    anchors.fill: parent
    radius: Theme.fs(9)
    color: caption.color
    opacity: mouse.pressed ? 0.18 : mouse.containsMouse ? 0.08 : 0
  }

  MenuText {
    id: caption
    anchors.centerIn: parent
    text: root.label
    size: root.metrics.text
    strong: true
    color: root.main ? Theme.accentInk
      : root.kind === "danger" ? Theme.menuBad : Theme.menuInk
  }

  MouseArea {
    id: mouse
    anchors.fill: parent
    hoverEnabled: true
    cursorShape: Qt.PointingHandCursor
    onClicked: root.clicked()
  }
}
