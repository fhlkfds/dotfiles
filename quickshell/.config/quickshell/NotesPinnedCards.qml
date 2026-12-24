import QtQuick
import Quickshell.Io

// One card per pinned note. Each follows its own file, so an edit from the
// panel or from another program shows up, and a deleted file hides its card.
Column {
  id: cards
  width: Theme.fs(260)
  spacing: Theme.gapM

  Repeater {
    model: NotesState.pins

    Rectangle {
      id: card
      required property string modelData
      readonly property string text: file.loaded ? file.text().trim() : ""
      visible: text !== ""
      width: cards.width
      height: body.height + 2 * Theme.gapL
      radius: Theme.menuRadius
      color: Theme.bg
      border.width: 1
      border.color: Theme.surfaceAlt

      FileView {
        id: file
        path: card.modelData
        watchChanges: true
        printErrors: false
        onFileChanged: reload()
      }

      Text {
        id: body
        x: Theme.gapL
        y: Theme.gapL
        width: parent.width - 2 * Theme.gapL
        text: card.text
        textFormat: Text.PlainText
        wrapMode: Text.Wrap
        maximumLineCount: 10
        elide: Text.ElideRight
        color: Theme.text
        font.family: Theme.uiFamily
        font.pixelSize: Theme.fs(14)
      }
    }
  }
}
