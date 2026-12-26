import QtQuick

// Title with a quieter line under it, and room for controls on the right.
Item {
  id: root
  property string title: ""
  property string note: ""
  property int size: 18
  property color tint: Theme.menuInk
  default property alias controls: controlRow.data

  implicitHeight: Math.max(words.implicitHeight, controlRow.implicitHeight)

  Column {
    id: words
    width: root.width - (controlRow.width > 0 ? controlRow.width + Theme.gapM : 0)
    spacing: Theme.fs(3)

    MenuText {
      width: parent.width
      elide: Text.ElideRight
      text: root.title
      size: root.size
      strong: true
      color: root.tint
    }

    MenuText {
      visible: text !== ""
      width: parent.width
      wrapMode: Text.WordWrap
      text: root.note
      color: Theme.menuDim
    }
  }

  Row {
    id: controlRow
    anchors.right: parent.right
    spacing: Theme.gapS
  }
}
