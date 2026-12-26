import QtQuick

// One item on the bar: a glyph, some text, or both. It paints no background of
// its own; state shows in the colour of the glyph and text.
//
// The hit area is the whole height of the bar, so a click on the very top row
// of the screen still lands.
Item {
  id: root
  property string glyph: ""
  property string label: ""
  property bool strong: false
  property color tint: Theme.barInk
  // True while the item's own menu is open.
  property bool open: false
  // 0..1 fills the item from the left, for work in progress. -1 hides it.
  property real progress: -1
  property int acceptedButtons: Qt.LeftButton
  readonly property alias hovered: mouse.containsMouse
  default property alias content: row.data
  signal clicked(int button)
  signal scrolled(real delta)

  implicitWidth: row.implicitWidth + Theme.fs(18)
  implicitHeight: Theme.barHeight

  Item {
    id: tile
    anchors.fill: parent
    anchors.topMargin: Theme.fs(6)
    anchors.bottomMargin: Theme.fs(6)

    Rectangle {
      anchors.fill: parent
      radius: Theme.fs(9)
      color: Theme.barInk
      opacity: mouse.pressed ? 0.2 : root.open || mouse.containsMouse ? 0.08 : 0
    }

    Rectangle {
      visible: root.progress >= 0
      width: Math.max(2, parent.width * Math.min(1, root.progress))
      height: parent.height
      radius: Math.min(Theme.fs(9), width / 2)
      color: Theme.barAccent
      opacity: 0.2
    }
  }

  Row {
    id: row
    anchors.centerIn: parent
    spacing: Theme.fs(5)

    Text {
      visible: text !== ""
      anchors.verticalCenter: parent.verticalCenter
      text: root.glyph
      color: root.tint
      font.family: Theme.glyphFamily
      font.pixelSize: Theme.fs(16)
    }

    MenuText {
      visible: text !== ""
      anchors.verticalCenter: parent.verticalCenter
      text: root.label
      strong: root.strong
      color: root.tint
    }
  }

  MouseArea {
    id: mouse
    anchors.fill: parent
    hoverEnabled: root.acceptedButtons !== Qt.NoButton
    cursorShape: hoverEnabled ? Qt.PointingHandCursor : Qt.ArrowCursor
    acceptedButtons: root.acceptedButtons
    onClicked: event => root.clicked(event.button)
    onWheel: event => root.scrolled(event.angleDelta.y)
  }
}
